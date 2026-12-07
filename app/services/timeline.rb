class Timeline
  WINDOWS = {"24h" => 24.hours, "7d" => 7.days, "30d" => 30.days}.freeze
  attr_reader :segments, :coverage, :offered_coverage, :availability

  def initialize(observations, window:, now: Time.current)
    start = now - WINDOWS.fetch(window)
    # A sample is evidence for at most one polling interval. Explicit gaps stay unknown.
    entries = observations.sort_by(&:first_seen_at).filter_map do |row|
      left = [row.first_seen_at, start].max
      right = [row.last_seen_at + row.interval_seconds, now].min
      [left, right, row.state] if right > left
    end
    events = Hash.new { |hash, time| hash[time] = [] }
    entries.each_with_index do |(left, right, state), rank|
      events[left] << [:start, rank, state]
      events[right] << [:finish, rank, state]
    end
    points = ([start, now] + events.keys).uniq.sort
    active = {}
    spans = points.each_cons(2).map do |left, right|
      events[left].each do |kind, rank, state|
        (kind == :start) ? active[rank] = state : active.delete(rank)
      end
      state = active.empty? ? "unknown" : active.fetch(active.keys.max)
      {start: left, finish: right, state: state, percent: (right - left) / (now - start) * 100}
    end
    # A tooltip describes the whole continuous opportunity, not each poll.
    # Unknown gaps remain separate periods, even between matching states.
    @segments = spans.each_with_object([]) do |span, periods|
      previous = periods.last
      if previous && previous[:state] == span[:state] && previous[:finish] == span[:start]
        previous[:finish] = span[:finish]
        previous[:percent] += span[:percent]
      else
        periods << span.dup
      end
    end
    known = @segments.reject { |s| s[:state] == "unknown" }.sum { |s| s[:finish] - s[:start] }
    offered = @segments.select { |s| %w[available unavailable].include?(s[:state]) }.sum { |s| s[:finish] - s[:start] }
    available = @segments.select { |s| s[:state] == "available" }.sum { |s| s[:finish] - s[:start] }
    @coverage = known / (now - start) * 100
    @offered_coverage = offered / (now - start) * 100
    @availability = offered.positive? ? available / offered * 100 : nil
  end
end
