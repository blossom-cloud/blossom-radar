class RadarQueries
  class InvalidArguments < StandardError; end

  PROVIDERS = {"hetzner" => "Hetzner", "digitalocean" => "DigitalOcean"}.freeze
  GUIDE = {
    catalog_scope: PublicEvidence::DESCRIPTION,
    supply: "Provider-reported ability to order a Server size in a region, not workload uptime or a guarantee of allocation.",
    states: {available: "Reported as available to order.", unavailable: "Reported as unavailable to order.", not_offered: "No longer offered in this region.", unknown: "No current usable evidence; do not infer availability or unavailability."},
    freshness: "Read observed_at and fresh before using current state or price. A stale observation has state unknown; its last quoted price may also have changed.",
    availability_percent: "Available time divided by available plus unavailable time in the selected window. Null when no offered time was observed.",
    coverage_percent: "Percent of the selected window with known evidence. Always read alongside availability; gaps stay unknown.",
    offered_coverage_percent: "Percent of the window observed as available or unavailable. Excludes unknown and not-offered time.",
    prices: "Original currencies and quoted price bases are preserved. Compare matching currency and price_basis; Radar does not convert currencies. Hetzner gross quotes include quoted tax; DigitalOcean list quotes may exclude account-specific charges.",
    picks: "Region-specific x86 recommendations with steady observed supply. Picks use seven-day evidence and may be empty; use the full catalog for alternatives.",
    units: "Memory is in bytes and GiB (1024 cubed bytes). Prices are decimal strings to preserve precision. Timestamps are UTC ISO 8601. Percentages range from 0 to 100.",
    provider_availability: AvailabilitySignal::NOTES,
    availability_basis: "regional_supply describes provider-reported regional supply; catalog_listing describes API catalog listings. Neither measures successful provisioning. State unknown is displayed as Not confirmed for DigitalOcean."
  }.freeze

  def initialize(base_url:, now: Time.current)
    @base_url = base_url.delete_suffix("/")
    @now = now
  end

  def call(operation, arguments = {})
    @source = nil
    @pagination = nil
    @arguments = RadarInterface.arguments(operation, arguments)
    @window = @arguments.fetch(:window, "7d")
    data = public_send(operation)
    {version: 1, generated_at: @now.iso8601, data: data, **(@pagination ? {pagination: @pagination} : {}),
     links: {developers: "#{@base_url}/developers", data_guide: "#{@base_url}/developers#reading-results"}}
  end

  def list_providers
    sources = Source.public_sources.index_by(&:provider)
    PROVIDERS.map do |code, name|
      source = sources[code]
      {provider: code, name: name, observed_at: source&.last_success_at&.iso8601,
       availability_basis: AvailabilitySignal::BASIS.fetch(code), availability_note: AvailabilitySignal::NOTES.fetch(code)}
    end
  end

  def list_regions
    scope.distinct.order(:region).pluck(:region).map do |code|
      {provider: @arguments[:provider], region: code, name: RadarHelper::REGION_NAMES.fetch(@arguments[:provider], {}).fetch(code, code)}
    end
  end

  def search_server_sizes
    validate_price_comparison
    latest = PublicEvidence.latest(scope).to_a.select { |row| matches?(row) }
    groups = PublicEvidence.rows(scope.where(server_type: latest.map(&:server_type)), window: @window, now: @now).group_by(&:server_type)
    sizes = latest.map { |row| serialize(row, Timeline.new(groups.fetch(row.server_type), window: @window, now: @now)) }
    sizes.select! { |row| !row[:availability_percent].nil? && row[:availability_percent] >= @arguments[:min_availability] } if @arguments[:min_availability]
    sizes.select! { |row| row[:coverage_percent] >= @arguments[:min_coverage] } if @arguments[:min_coverage]
    paginate(sort_sizes(sizes))
  end

  def get_availability_history
    latest = scope.order(last_seen_at: :desc, id: :desc).first!
    timeline = Timeline.new(PublicEvidence.rows(scope, window: @window, now: @now), window: @window, now: @now)
    intervals = timeline.segments.map { |span| {start: span[:start].iso8601, finish: span[:finish].iso8601, state: span[:state], state_label: AvailabilitySignal.history_label(@arguments[:provider], span[:state])} }
    {server: serialize(latest, timeline), intervals: paginate(intervals)}
  end

  def get_blossom_picks
    return paginate([]) unless source

    @window = BlossomPicks::WINDOW
    picks = BlossomPicks.call(source, now: @now)
    rows = PublicEvidence.latest(scope).to_a.select { |row| picks.key?([row.server_type, row.region]) }
    groups = PublicEvidence.rows(scope.where(server_type: rows.map(&:server_type)), window: @window, now: @now).group_by { |row| [row.server_type, row.region] }
    paginate(rows.map { |row| serialize(row, Timeline.new(groups.fetch([row.server_type, row.region]), window: @window, now: @now)) })
  end

  def get_data_guide
    GUIDE
  end

  private

  def source
    @source ||= Source.public_sources.find_by(provider: @arguments[:provider])
  end

  def scope
    result = source ? source.observations : Observation.none
    result = result.where(region: @arguments[:region]) if @arguments[:region]
    result = result.where(server_type: @arguments[:server_type]) if @arguments[:server_type]
    PublicEvidence.eligible(result)
  end

  def validate_price_comparison
    return unless @arguments.key?(:max_monthly_price) || @arguments[:sort] == "price"
    return if @arguments[:currency] && @arguments[:price_basis]

    raise InvalidArguments, "currency and price_basis are required for price limits or price sorting."
  end

  def matches?(row)
    %i[architecture currency price_basis].each do |field|
      return false if @arguments[field] && row.public_send(field) != @arguments[field]
    end
    return false if @arguments[:q] && !row.server_type.downcase.include?(@arguments[:q].downcase)
    return false if @arguments[:min_vcpus] && row.vcpus < @arguments[:min_vcpus]
    return false if @arguments[:min_memory_gb] && row.memory_bytes < @arguments[:min_memory_gb] * 1.gigabyte
    return false if @arguments[:max_monthly_price] && (!row.monthly_price || row.monthly_price > @arguments[:max_monthly_price])
    return false if @arguments[:state] && row.current_state(now: @now) != @arguments[:state]

    true
  end

  def serialize(row, timeline)
    {provider: @arguments[:provider], region: row.region, server_type: row.server_type, architecture: row.architecture,
     vcpus: row.vcpus.to_f, memory_bytes: row.memory_bytes, memory_gb: row.memory_bytes.to_f / 1.gigabyte,
     monthly_price: row.monthly_price&.to_s("F"), currency: row.currency, price_basis: row.price_basis,
     state: row.current_state(now: @now), state_label: AvailabilitySignal.label(@arguments[:provider], row.current_state(now: @now)),
     availability_basis: AvailabilitySignal::BASIS.fetch(@arguments[:provider]), observed_at: row.last_seen_at.iso8601, fresh: row.fresh?(now: @now),
     window: @window, window_start: (@now - Timeline::WINDOWS.fetch(@window)).iso8601, window_end: @now.iso8601,
     availability_percent: timeline.availability, coverage_percent: timeline.coverage, offered_coverage_percent: timeline.offered_coverage,
     evidence_url: "#{@base_url}/history/#{@arguments[:provider]}/#{row.region}/#{ERB::Util.url_encode(row.server_type)}?window=#{@window}"}
  end

  def sort_sizes(sizes)
    field = {"price" => :monthly_price, "availability" => :availability_percent}[@arguments[:sort]]
    return sizes.sort_by { |row| [row[:vcpus], row[:memory_bytes], row[:server_type]] }.then { |rows| (@arguments[:direction] == "desc") ? rows.reverse : rows } unless field

    known, unknown = sizes.partition { |row| !row[field].nil? }
    sign = (@arguments[:direction] == "desc") ? -1 : 1
    known.sort_by { |row| [sign * row[field].to_f, row[:server_type]] } + unknown.sort_by { |row| row[:server_type] }
  end

  def paginate(rows)
    offset = @arguments.fetch(:offset, 0)
    limit = @arguments.fetch(:limit, 50)
    next_offset = offset + limit
    @pagination = {limit: limit, offset: offset, total: rows.length, next_offset: (next_offset < rows.length) ? next_offset : nil}
    rows.slice(offset, limit) || []
  end
end
