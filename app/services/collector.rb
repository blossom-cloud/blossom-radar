class Collector
  DIMENSIONS = %w[state architecture vcpus memory_bytes monthly_price currency price_basis interval_seconds].freeze

  def self.polling_interval
    seconds = Integer(ENV.fetch("RADAR_COLLECTION_INTERVAL_SECONDS", "3300"))
    raise ArgumentError, "Invalid collection interval" unless seconds.between?(30, 3300)
    seconds
  end

  def self.collect_all
    sources = configured_sources
    sources.each do |config|
      provider, key, token = config.values_at("provider", "key", "token")
      adapter = {"hetzner" => Providers::Hetzner, "digitalocean" => Providers::Digitalocean}.fetch(provider)
      source = Source.find_or_create_by!(key: key) { |s| s.provider = provider }
      raise "provider mismatch" unless source.provider == provider
      source.update!(enabled: true)
      new(source).call { adapter.new(ProviderClient.new(provider, token)).rows }
    end
  end

  def self.configured_sources
    sources = %w[hetzner digitalocean].filter_map do |provider|
      token = ENV["#{provider.upcase}_TOKEN"]
      key = ENV["#{provider.upcase}_SOURCE_KEY"]
      {"provider" => provider, "key" => key, "token" => token} if token.present? && key.present?
    end
    extra = JSON.parse(ENV.fetch("RADAR_EXTRA_SOURCES", "[]"))
    raise ArgumentError, "Invalid additional sources" unless extra.is_a?(Array)
    sources.concat(extra)
    valid = sources.all? do |source|
      source.is_a?(Hash) && %w[hetzner digitalocean].include?(source["provider"]) &&
        %w[key token].all? { |key| source[key].is_a?(String) && source[key].present? }
    end
    raise ArgumentError, "Invalid additional sources" unless valid && sources.map { |s| s["key"] }.uniq.size == sources.size
    sources
  rescue JSON::ParserError
    # Parser messages can contain credentials from the input.
    raise ArgumentError, "Invalid additional sources", cause: nil
  end

  def initialize(source)
    @source = source
  end

  def call
    # One writer per source, even when the scheduler overlaps a manual run.
    @source.with_lock do
      run = @source.collection_runs.create!(started_at: Time.current, status: "running")
      begin
        rows = yield
        raise ProviderClient::Failure, "empty_catalog" if rows.empty?
        keys = rows.map { |r| [r.fetch(:region), r.fetch(:server_type)] }
        raise ProviderClient::Failure, "duplicate_rows" unless keys.uniq.length == keys.length
        now = Time.current
        initial_availability = AvailabilityDelivery.enabled? && @source.availability_bootstrapped_at.nil?
        newly_available = []
        Observation.transaction(requires_new: true) do
          rows.each do |attrs|
            candidate = Observation.new(attrs.merge(source_id: @source.id, first_seen_at: now, last_seen_at: now,
              interval_seconds: [(self.class.polling_interval * 1.2).ceil, 3600].min))
            candidate.validate!
            previous = @source.observations.where(region: candidate.region, server_type: candidate.server_type).order(last_seen_at: :desc, id: :desc).first
            if candidate.state == "available" && (initial_availability || !previous || previous.state != "available" || previous.current_state(now: now) == "unknown" || previous.interval_seconds != candidate.interval_seconds)
              newly_available << {region: candidate.region, arch: candidate.architecture, server_type: candidate.server_type}
            end
            same = previous && previous.import_key.nil? && previous.last_seen_at >= now - previous.interval_seconds && DIMENSIONS.all? { |key| previous[key] == candidate[key] }
            if same
              previous.update!(last_seen_at: now)
            else
              candidate.save!
            end
          end
          @source.update!(last_success_at: now, availability_bootstrapped_at: initial_availability ? now : @source.availability_bootstrapped_at)
          AvailabilityDelivery.record!(provider: @source.provider, sizes: newly_available, observed_at: now)
          run.update!(status: "succeeded", completed_at: now, row_count: rows.size)
        end
      rescue => error
        # Never persist upstream bodies, exception messages, or credentials.
        run.update!(status: "failed", completed_at: Time.current, error_code: error.class.name)
        Rails.logger.warn("Radar collection failed source_id=#{@source.id} error=#{error.class.name}")
        return false
      end
    end
    # Outside the source transaction: an unavailable consumer cannot roll back
    # provider observations or hold their collection lock during HTTP.
    AvailabilityDelivery.deliver_pending
    true
  end
end
