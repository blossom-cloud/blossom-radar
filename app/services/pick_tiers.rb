# The picks strip: each capacity tier's pick beside the cheapest x86 size and the Arm option of the same capacity,
# with each one's seven-day availability, so visitors can see why the pick won.
class PickTiers
  Option = Struct.new(:row, :availability, :coverage)
  Tier = Struct.new(:vcpus, :memory_gb, :pick, :pick_evidence, :cheapest, :arm)

  def self.call(source, region:, picks:, now: Time.current)
    return [] unless source && region

    observations = source.observations.where(region: region)
    latest = observations.select("DISTINCT ON (server_type) observations.*")
      .reorder(:server_type, last_seen_at: :desc, id: :desc).to_a
    since = now - Timeline::WINDOWS.fetch(BlossomPicks::WINDOW) - 1.hour
    history = ->(name) { observations.where(server_type: name).where("last_seen_at >= ?", since).to_a }
    option = lambda do |row|
      next unless row
      timeline = Timeline.new(history.call(row.server_type), window: BlossomPicks::WINDOW, now: now)
      Option.new(row: row, availability: timeline.availability, coverage: timeline.coverage)
    end

    BlossomPicks::TIERS.map do |cpu, memory|
      matches = latest.select { |row| row.vcpus == cpu && row.memory_bytes == memory.gigabytes && row.monthly_price&.positive? }
      offered = matches.reject { |row| row.current_state(now: now) == "not_offered" }
      pick_row = matches.find { |row| picks.key?([row.server_type, region]) }
      cheapest = offered.select { |row| row.architecture == "x86" && (pick_row.nil? || row.currency == pick_row.currency) }
        .min_by { |row| [row.monthly_price, row.server_type] }
      cheapest = nil if pick_row && cheapest&.server_type == pick_row.server_type
      arm = offered.select { |row| row.architecture == "arm" }.min_by { |row| [row.monthly_price, row.server_type] }

      Tier.new(vcpus: cpu, memory_gb: memory, pick: pick_row, pick_evidence: pick_row && picks.fetch([pick_row.server_type, region]),
        cheapest: option.call(cheapest), arm: option.call(arm))
    end
  end
end
