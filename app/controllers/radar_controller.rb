class RadarController < ApplicationController
  DEFAULT_REGIONS = {"hetzner" => "fsn1", "digitalocean" => "nyc3"}.freeze
  SORTS = %w[size price availability].freeze
  PRICE_STEPS = [5, 10, 20, 50, 100, 200, 500, 1000, 2000, 5000].freeze
  AVAILABLE_STEPS = %w[100 99 95 90].freeze

  layout -> { (params[:radar_fragment] == "1") ? false : "application" }
  before_action :filters

  # The server loads every eligible size for one provider, region and window. Architecture, picks and the filters above the
  # columns only narrow rows already on the page: the server marks them hidden and radar.js applies the same rules instantly.
  def index
    @source = Source.public_sources.find_by(provider: @provider)
    @now = Time.current
    scope = PublicEvidence.eligible(@source ? @source.observations : Observation.none)
    @architectures = %w[x86 arm] & scope.distinct.pluck(:architecture)
    valid = @architectures.include?(@architecture) || (@architecture == "all" && @architectures.many?)
    @architecture = @architectures.first unless valid
    @regions = scope.distinct.order(:region).pluck(:region)
    @region_options = @regions
    @region = params[:region].presence if @regions.include?(params[:region])
    if @view == "bars" && @region.nil?
      # Start in a region that has the selected architecture.
      candidates = %w[x86 arm].include?(@architecture) ? scope.where(architecture: @architecture).distinct.order(:region).pluck(:region) : @regions
      preferred = DEFAULT_REGIONS.fetch(@provider)
      @region = candidates.include?(preferred) ? preferred : (candidates.first || @regions.first)
    end
    scope = scope.where(region: @region) if @region
    rows = PublicEvidence.rows(scope, window: @window, now: @now)
    @groups = rows.group_by { |r| [r.server_type, r.region] }
    @refresh_at = next_refresh_at(@groups.values.map(&:last))
    @sizes = rows.group_by(&:server_type).sort_by { |name, group| [group.last.vcpus || 0, group.last.memory_bytes || 0, (group.last.architecture == "x86") ? 0 : 1, name] }
    @regions = [@region] if @region
    @timelines = @groups.transform_values { |group| Timeline.new(group, window: @window, now: @now) }
    @picks = BlossomPicks.call(@source, now: @now)
    @pick_sizes = @picks.keys.select { |_, region| @regions.include?(region) }.map(&:first).to_set
    bars if @view == "bars" && @region
    @size_order = @sizes.each_with_index.to_h { |(name, _), index| [name, index] }
    sort_bars if @states
    samples = @sizes.map { |_, group| group.last }
    @cpu_options = capacity_options(samples.map { |row| row.vcpus.to_f })
    @memory_options = capacity_options(samples.map { |row| row.memory_bytes.to_f / 1.gigabyte })
    @cpu = nil unless @cpu_options.include?(@cpu)
    @memory = nil unless @memory_options.include?(@memory)
    column_filters(samples) if @states
    @matches = @sizes.select { |name, group| matches?(name, group.last) }.map(&:first).to_set
    return unless @states

    shown = @states.slice(*@matches)
    @offered_count = shown.values.count { |state| %w[available unavailable].include?(state) }
    @available_count = shown.values.count("available")
  end

  def show
    @source = Source.public_sources.find_by!(provider: params[:provider])
    @now = Time.current
    scope = PublicEvidence.eligible(@source.observations.where(region: params[:region], server_type: params[:server_type]))
    @latest = scope.order(last_seen_at: :desc, id: :desc).first!
    @refresh_at = next_refresh_at([@latest])
    @rows = PublicEvidence.rows(scope, window: @window, now: @now)
    @timeline = Timeline.new(@rows, window: @window, now: @now)
    @pick = BlossomPicks.call(@source, now: @now)[[@latest.server_type, @latest.region]]
  end

  private

  def next_refresh_at(observations)
    deadlines = observations.flat_map { |row| [row.last_seen_at + row.interval_seconds, row.fresh_until] }
    deadlines << @source.last_success_at + Observation::FRESHNESS_WINDOW if @source&.last_success_at
    deadlines.select { |deadline| deadline >= @now }.min
  end

  def sort_bars
    if @sort == "size"
      @sizes.reverse! if @dir == "desc"
      return
    end

    latest = ->(name) { @groups.fetch([name, @region]).last }
    value = (@sort == "price") ? ->(name) { latest.call(name).monthly_price } : ->(name) { @timelines.fetch([name, @region]).availability }
    sign = (@dir == "desc") ? -1 : 1
    # Missing prices or availability sort last in either direction; ties keep the size order.
    known, unknown = @sizes.partition { |name, _| value.call(name) }
    @sizes = known.each_with_index.sort_by { |(name, _), index| [sign * value.call(name), index] }.map(&:first) + unknown
  end

  # Sizes that cannot be ordered are left out of the page until asked for, so that choice reloads.
  def bars
    @states = @sizes.to_h { |name, _| [name, @groups.fetch([name, @region]).last.current_state(now: @now)] }
    names = @sizes.map(&:first)
    @not_offered = names.select { |name| @states[name] == "not_offered" }
    # Sizes with no evidence in the window are usually retired; they hide with the sizes that are not offered.
    @inactive = names.select { |name| @states[name] != "not_offered" && @timelines.fetch([name, @region]).coverage.zero? }
    @hidden = @not_offered + @inactive
    @size_architectures = @sizes.to_h { |name, group| [name, group.last.architecture] }
    @sizes.reject! { |name, _| @hidden.include?(name) } unless @show_not_offered
    @tiers = PickTiers.call(@source, region: @region, picks: @picks, now: @now)
  end

  # Price, supply now and availability belong to one region, so only the Server sizes table filters on them.
  # Compare regions keeps the values for the way back.
  def column_filters(samples)
    prices = samples.filter_map { |row| row.monthly_price&.to_f }
    @price_options = PRICE_STEPS.select { |step| prices.any? { |price| price <= step } && prices.any? { |price| price > step } }.map(&:to_s)
    @now_options = Observation::STATES & @states.values_at(*@sizes.map(&:first))
    @currency = samples.find(&:monthly_price)&.currency
    @price = nil unless @price_options.include?(@price)
    @supply = nil unless @now_options.include?(@supply)
  end

  def matches?(name, row)
    return false unless @architecture == "all" || row.architecture == @architecture
    return false if @query.present? && !name.downcase.include?(@query.downcase)
    return false if @cpu && row.vcpus.to_f < @cpu.to_f
    return false if @memory && row.memory_bytes.to_f / 1.gigabyte < @memory.to_f
    return false if @picks_only && !@pick_sizes.include?(name)
    return true unless @states

    availability = @timelines.fetch([name, @region]).availability
    return false if @price && !(row.monthly_price && row.monthly_price <= @price.to_f)
    return false if @supply && @states.fetch(name) != @supply
    !@available || (!availability.nil? && availability.round(1) >= @available.to_f)
  end

  # "At least" choices come from the sizes on the page. The smallest value would match everything, so it is left out.
  def capacity_options(values)
    values.uniq.sort.drop(1).map { |value| capacity_key(value) }
  end

  def capacity_key(value)
    format("%.2f", value).sub(/\.?0+\z/, "")
  end

  def minimum(value)
    number = Float(value, exception: false)
    capacity_key(number) if number&.positive? && number.finite?
  end

  def filters
    @provider = %w[hetzner digitalocean].include?(params[:provider]) ? params[:provider] : "hetzner"
    @architecture = %w[x86 arm all].include?(params[:architecture]) ? params[:architecture] : "x86"
    @window = Timeline::WINDOWS.key?(params[:window]) ? params[:window] : "7d"
    @view = (params[:view] == "compare") ? "compare" : "bars"
    @query = params[:q].to_s.strip.first(60).presence
    @cpu = minimum(params[:cpu])
    @memory = minimum(params[:memory])
    @price = minimum(params[:price])
    @supply = params[:now] if Observation::STATES.include?(params[:now])
    @available = params[:available] if AVAILABLE_STEPS.include?(params[:available])
    @picks_only = params[:picks] == "1"
    @show_not_offered = params[:not_offered] == "1"
    @sort = SORTS.include?(params[:sort]) ? params[:sort] : "size"
    @dir = (params[:dir] == "desc") ? "desc" : "asc"
    no_store if params[:radar_fragment] == "1"
  end
end
