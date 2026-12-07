module RadarHelper
  REGION_NAMES = {
    "hetzner" => {"ash" => "Ashburn", "fsn1" => "Falkenstein", "hel1" => "Helsinki", "hil" => "Hillsboro", "nbg1" => "Nuremberg", "sin" => "Singapore"},
    "digitalocean" => {
      "ams3" => "Amsterdam", "atl1" => "Atlanta", "blr1" => "Bangalore", "fra1" => "Frankfurt", "lon1" => "London",
      "nyc1" => "New York", "nyc2" => "New York", "nyc3" => "New York", "sfo2" => "San Francisco", "sfo3" => "San Francisco",
      "sgp1" => "Singapore", "syd1" => "Sydney", "tor1" => "Toronto"
    }
  }.freeze
  CURRENCY_SYMBOLS = {"EUR" => "€", "USD" => "$"}.freeze
  ARCHITECTURE_LABELS = {"x86" => "x86", "arm" => "Arm", "all" => "x86 and Arm"}.freeze
  # Filters radar.js applies in the browser. Links that leave the page list the ones they carry along.
  ROW_FILTERS = "q cpu memory price now available picks".freeze
  PAGE_FILTERS = "#{ROW_FILTERS} architecture".freeze
  SORTED_FILTERS = "#{PAGE_FILTERS} sort dir".freeze

  def local_time_tag(timestamp)
    tag.time(timestamp.utc.strftime("%b %-d, %H:%M UTC"), datetime: timestamp.iso8601, data: {local_time: true})
  end

  def period_duration(segment)
    seconds = (segment[:finish] - segment[:start]).round
    return "less than a second" if seconds < 1

    parts = []
    [[86_400, "day"], [3_600, "hour"], [60, "minute"], [1, "second"]].each do |unit, name|
      count, seconds = seconds.divmod(unit)
      parts << pluralize(count, name) if count.positive?
      break if parts.size == 2
    end
    parts.join(" ")
  end

  def availability_filters
    {provider: @provider, architecture: @architecture, window: @window, region: @region, view: @view, **row_filters,
     not_offered: (@show_not_offered ? "1" : nil), sort: @sort, dir: @dir}
  end

  def filter_path(**changes)
    root_path(availability_filters.merge(changes).compact_blank)
  end

  # The filters a Server size's history page hands back to the list it came from.
  def row_filters
    {q: @query, cpu: @cpu, memory: @memory, price: @price, now: @supply, available: @available, picks: (@picks_only ? "1" : nil)}
  end

  def history_link_params(name, region)
    {provider: @provider, region: region, server_type: name, window: @window, view: @view, **row_filters}.compact_blank
  end

  def history_link(name, region, **options)
    link_to name, history_path(history_link_params(name, region)), data: {carry: ROW_FILTERS}, **options
  end

  def architecture_options
    @architectures.many? ? @architectures + ["all"] : @architectures
  end

  # Text that depends on the architecture is rendered once per choice, so switching needs no request.
  def per_architecture(&block)
    safe_join(architecture_options.map { |architecture|
      tag.span(capture(architecture, &block), hidden: architecture != @architecture, data: {arch_show: architecture})
    })
  end

  def for_architecture(names, architecture)
    (architecture == "all") ? names : names.select { |name| @size_architectures[name] == architecture }
  end

  def name_filter(form: nil)
    tag.label do
      tag.span("Filter Server sizes by name", class: "visually-hidden") +
        search_field_tag(:q, @query, id: nil, form: form, placeholder: "Filter sizes…", autocomplete: "off", spellcheck: false, maxlength: 60)
    end
  end

  def select_filter(name, choices, selected, label:, any: "Any", form: nil)
    tag.label do
      tag.span(label, class: "visually-hidden") + select_tag(name, options_for_select([[any, ""]] + choices, selected), id: nil, form: form)
    end
  end

  # "At least" choices. The table header names the vCPU column, so only the toolbar spells that unit out.
  def cpu_choices(unit: nil)
    @cpu_options.map { |value| [["#{value}+", unit].compact.join(" "), value] }
  end

  def memory_choices
    @memory_options.map { |value| ["#{value}+ GB", value] }
  end

  def price_choices
    symbol = CURRENCY_SYMBOLS[@currency]
    @price_options.map { |value| [symbol ? "≤ #{symbol}#{value}" : "≤ #{value} #{@currency}", value] }
  end

  def available_choices
    RadarController::AVAILABLE_STEPS.map { |value| [(value == "100") ? "100%" : "#{value}%+", value] }
  end

  # What radar.js filters and sorts a row by.
  def row_data(name, row, index: nil, state: nil, timeline: nil)
    {name: name.downcase, arch: row.architecture, vcpus: row.vcpus.to_f, memory: row.memory_bytes.to_f / 1.gigabyte,
     pick: (@pick_sizes.include?(name) ? "" : nil), index: index, state: state, price: row.monthly_price&.to_f,
     availability: timeline&.availability, available: timeline&.availability&.round(1)}.compact
  end

  def provider_name(provider)
    {"hetzner" => "Hetzner", "digitalocean" => "DigitalOcean"}.fetch(provider)
  end

  def region_city(provider, region)
    REGION_NAMES.fetch(provider, {})[region]
  end

  def region_label(provider, region)
    city = region_city(provider, region)
    city ? "#{city} (#{region})" : region
  end

  def architecture_label(architecture)
    ARCHITECTURE_LABELS.fetch(architecture, architecture)
  end

  def state_label(state)
    AvailabilitySignal.label(@provider, state)
  end

  def history_state_label(state)
    AvailabilitySignal.history_label(@provider, state)
  end

  def digitalocean?
    @provider == "digitalocean"
  end

  def availability_note
    AvailabilitySignal::NOTES.fetch(@provider)
  end

  def current_availability_label
    digitalocean? ? "Reported availability" : "Current supply"
  end

  def availability_history_label
    digitalocean? ? "API-reported availability" : "Supply history"
  end

  def percent(value)
    return "<0.1%" if value&.positive? && value < 0.1
    value ? "#{number_with_precision(value, precision: 1)}%" : "—"
  end

  def price(row)
    return "Price unknown" unless row.monthly_price
    "#{row.currency} #{number_with_precision(row.monthly_price, precision: 2)} / mo"
  end

  def money(amount, currency)
    return "—" unless amount
    symbol = CURRENCY_SYMBOLS[currency]
    formatted = number_with_precision(amount, precision: 2)
    symbol ? "#{symbol}#{formatted}" : "#{currency} #{formatted}"
  end

  def vcpus(row)
    number_with_precision(row.vcpus, precision: 2, strip_insignificant_zeros: true)
  end

  def memory_gb(row)
    number_with_precision(row.memory_bytes.to_f / 1024**3, precision: 2, strip_insignificant_zeros: true)
  end

  # Rows that were tracked for only part of the window say how long, instead of a coverage percentage.
  def tracked_note(coverage, window)
    return if coverage >= 90
    hours = coverage / 100 * Timeline::WINDOWS.fetch(window) / 1.hour
    return "no recent data" if hours < 1
    (hours >= 24) ? "tracked #{pluralize((hours / 24).floor, "day")}" : "tracked #{hours.round}h"
  end

  def availability_tone(value)
    return "unknown" unless value
    return "good" if value >= 99
    (value >= 90) ? "fair" : "poor"
  end

  def heat_class(timeline, state)
    (state == "not_offered") ? "not-offered" : availability_tone(timeline.availability)
  end

  def window_label(window)
    {"24h" => "last 24 hours", "7d" => "last 7 days", "30d" => "last 30 days"}.fetch(window)
  end

  def sort_header(label, key, numeric: false)
    current = @sort == key
    next_dir = if current
      (@dir == "asc") ? "desc" : "asc"
    else
      (key == "availability") ? "desc" : "asc"
    end
    aria = if current
      (@dir == "asc") ? "ascending" : "descending"
    else
      "none"
    end
    tag.th(scope: "col", class: ("num" if numeric), aria: {sort: aria}) do
      link_to(label, filter_path(sort: key, dir: next_dir), class: "sort", data: {sort: key, carry: PAGE_FILTERS})
    end
  end
end
