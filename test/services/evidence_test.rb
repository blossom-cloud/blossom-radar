require "test_helper"
require "tempfile"

class EvidenceTest < ActiveSupport::TestCase
  setup do
    @source = Source.create!(key: "fixture", provider: "hetzner", primary: true, enabled: true)
    @attrs = {region: "fsn1", server_type: "cx23", architecture: "x86", state: "available", vcpus: 2, memory_bytes: 4 * 1024**3, monthly_price: 4.5, currency: "EUR", price_basis: "gross"}
  end

  test "invalid additional source configuration never reveals credentials" do
    original = ENV["RADAR_EXTRA_SOURCES"]
    ENV["RADAR_EXTRA_SOURCES"] = '[{"token":"private-fixture-token"'
    error = assert_raises(ArgumentError) { Collector.configured_sources }
    assert_equal "Invalid additional sources", error.message
    assert_nil error.cause
  ensure
    ENV["RADAR_EXTRA_SOURCES"] = original
  end

  test "failed or partial collection preserves last successful catalog" do
    travel_to Time.utc(2026, 11, 1, 12) do
      assert Collector.new(@source).call { [@attrs] }
      success = @source.reload.last_success_at
      assert_not Collector.new(@source).call { [@attrs.merge(state: "unavailable"), @attrs.merge(server_type: "bad", state: "invalid")] }
      assert_equal 1, @source.observations.count
      assert_equal "available", @source.observations.first.state
      assert_equal success, @source.reload.last_success_at
      assert_equal "failed", @source.collection_runs.order(:id).last.status
    end
  end

  test "collection gap stays unknown and stale status is never available" do
    start = Time.utc(2026, 11, 1, 12)
    travel_to(start) { Collector.new(@source).call { [@attrs] } }
    travel_to(start + 85.minutes) { Collector.new(@source).call { [@attrs] } }
    assert_equal 2, @source.observations.count
    timeline = Timeline.new(@source.observations, window: "24h", now: start + 2.hours)
    assert_in_delta 95.0 / (24 * 60) * 100, timeline.coverage, 0.001
    assert_equal "unknown", @source.observations.first.current_state(now: start + 3.hours)
  end

  test "55 minute polling preserves a steady window despite completion jitter" do
    start = Time.utc(2026, 11, 1, 12)
    8.times do |i|
      travel_to(start + i * 55.minutes + i.seconds) { Collector.new(@source).call { [@attrs] } }
    end
    assert_equal 1, @source.observations.count
    assert_equal start, @source.observations.first.first_seen_at
    assert_operator @source.observations.first.last_seen_at - start, :>, 6.hours
  end

  test "overlapping imports and live samples count time once" do
    now = Time.utc(2026, 11, 1, 12)
    a = @source.observations.create!(@attrs.merge(first_seen_at: now - 2.hours, last_seen_at: now - 1.hour))
    b = @source.observations.create!(@attrs.merge(first_seen_at: now - 1.hour, last_seen_at: now))
    timeline = Timeline.new([a, b], window: "24h", now: now)
    assert_in_delta 100.0 * 2 / 24, timeline.coverage, 0.001
    assert_equal 100, timeline.availability
    assert_equal 1, timeline.segments.count { |segment| segment[:state] == "available" }
  end

  test "continuous periods merge across polling boundaries but never across missing evidence" do
    now = Time.utc(2026, 11, 1, 12)
    row = Struct.new(:first_seen_at, :last_seen_at, :interval_seconds, :state)
    samples = [row.new(now - 30.minutes, now - 25.minutes, 60, "available"),
      row.new(now - 24.minutes, now - 20.minutes, 60, "available"),
      row.new(now - 15.minutes, now - 10.minutes, 60, "available")]
    timeline = Timeline.new(samples, window: "24h", now: now)
    available = timeline.segments.select { |segment| segment[:state] == "available" }
    assert_equal 2, available.size
    assert_equal 11.minutes, available.first[:finish] - available.first[:start]
    assert timeline.segments.any? { |segment| segment[:state] == "unknown" && segment[:start] == now - 19.minutes && segment[:finish] == now - 15.minutes }
    assert_in_delta 100, timeline.segments.sum { |segment| segment[:percent] }, 0.00001
  end

  test "import is idempotent and older export cannot truncate final delta" do
    now = Time.utc(2026, 11, 1, 12)
    row = @attrs.except(:architecture, :state, :price_basis).stringify_keys.merge("arch" => "x86", "available" => true, "provider_name" => "hetzner", "source_key" => @source.key, "legacy_id" => 42, "first_seen_at" => (now - 1.hour).iso8601, "last_seen_at" => now.iso8601)
    archive = {version: 1, sources: [{key: @source.key, provider: "hetzner"}], observations: [row]}
    Tempfile.create(["radar", ".json"]) do |file|
      file.write(JSON.generate(archive))
      file.flush
      2.times { HistoryImport.call(file.path) }
      assert_equal 1, @source.observations.count
      row["last_seen_at"] = (now + 1.hour).iso8601
      File.write(file.path, JSON.generate(archive))
      HistoryImport.call(file.path)
      row["last_seen_at"] = now.iso8601
      File.write(file.path, JSON.generate(archive))
      HistoryImport.call(file.path)
      assert_equal now + 1.hour, @source.observations.first.last_seen_at
    end
  end
end
