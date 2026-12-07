class BlossomPicks
  # Balanced x86 capacity tiers, with Hetzner CX and CPX alternatives.
  SHORTLIST = {
    "hetzner" => {"cx23" => [2, 4], "cpx22" => [2, 4], "cx33" => [4, 8], "cpx32" => [4, 8], "cx43" => [8, 16], "cpx42" => [8, 16]},
    "digitalocean" => {"s-2vcpu-4gb" => [2, 4], "s-4vcpu-8gb" => [4, 8], "s-8vcpu-16gb" => [8, 16]}
  }.freeze
  TIERS = [[2, 4], [4, 8], [8, 16]].freeze
  WINDOW = "7d"
  MIN_COVERAGE = 80
  MIN_AVAILABILITY = 95

  def self.call(source, now: Time.current)
    return {} unless source&.enabled?

    shortlist = SHORTLIST.fetch(source.provider, {})
    rows = source.observations.where(server_type: shortlist.keys)
      .where("last_seen_at >= ?", now - Timeline::WINDOWS.fetch(WINDOW) - 1.hour)
    candidates = rows.group_by { |row| [row.server_type, row.region] }.filter_map do |key, history|
      latest = history.max_by { |row| [row.last_seen_at, row.id] }
      cpu, memory = shortlist.fetch(latest.server_type)
      next unless latest.architecture == "x86" && latest.vcpus == cpu && latest.memory_bytes == memory.gigabytes
      next unless latest.current_state(now: now) == "available" && latest.monthly_price&.positive?
      next unless latest.currency.present? && latest.price_basis.present?

      timeline = Timeline.new(history, window: WINDOW, now: now)
      coverage = timeline.offered_coverage
      next unless coverage >= MIN_COVERAGE && timeline.availability && timeline.availability >= MIN_AVAILABILITY

      {key: key, latest: latest, evidence: {availability: timeline.availability, coverage: coverage}}
    end

    candidates.group_by { |candidate| candidate[:latest].values_at(:region, :vcpus, :memory_bytes) }.filter_map do |_, tier|
      # Never rank prices in different currencies or on different tax bases.
      next unless tier.map { |candidate| candidate[:latest].values_at(:currency, :price_basis) }.uniq.one?

      best = tier.min_by { |candidate| [candidate[:latest].monthly_price, candidate[:key].first] }
      [best[:key], best[:evidence]]
    end.to_h
  end
end
