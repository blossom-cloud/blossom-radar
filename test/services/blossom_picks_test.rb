require "test_helper"

class BlossomPicksTest < ActiveSupport::TestCase
  setup do
    @now = Time.utc(2026, 11, 7, 12)
    @source = Source.create!(key: "picks-fixture", provider: "hetzner", primary: true, enabled: true)
    @attrs = {region: "fsn1", server_type: "cpx22", architecture: "x86", state: "available", vcpus: 2, memory_bytes: 4.gigabytes, monthly_price: 19.49, currency: "EUR", price_basis: "gross"}
  end

  test "regional evidence distinguishes a steady fallback from intermittent cheaper supply" do
    observe(first_seen_at: @now - 7.days, last_seen_at: @now)
    observe(region: "nbg1", state: "unavailable", first_seen_at: @now - 7.days, last_seen_at: @now - 1.day)
    observe(region: "nbg1", first_seen_at: @now - 1.day, last_seen_at: @now)
    observe(server_type: "cx23", monthly_price: 5.49, state: "unavailable", first_seen_at: @now - 7.days, last_seen_at: @now - 1.day)
    observe(server_type: "cx23", monthly_price: 5.49, first_seen_at: @now - 1.day, last_seen_at: @now)
    assert_equal [["cpx22", "fsn1"]], BlossomPicks.call(@source, now: @now).keys
  end

  test "a fresh sample alone does not establish a recommendation" do
    observe(first_seen_at: @now - 1.hour, last_seen_at: @now)
    assert_empty BlossomPicks.call(@source, now: @now)
  end

  test "retired history cannot inflate supply coverage" do
    observe(state: "not_offered", first_seen_at: @now - 7.days, last_seen_at: @now - 1.hour)
    observe(first_seen_at: @now - 1.hour, last_seen_at: @now)
    assert_empty BlossomPicks.call(@source, now: @now)
  end

  test "stale evidence and disabled sources lose their picks" do
    record = observe(first_seen_at: @now - 7.days, last_seen_at: @now - 3.hours)
    assert_empty BlossomPicks.call(@source, now: @now)
    record.update!(last_seen_at: @now)
    @source.update!(enabled: false)
    assert_empty BlossomPicks.call(@source, now: @now)
  end

  test "unknown prices and sizes outside the curated shortlist do not earn picks" do
    observe(monthly_price: nil, first_seen_at: @now - 7.days, last_seen_at: @now)
    observe(server_type: "cx53", first_seen_at: @now - 7.days, last_seen_at: @now)
    assert_empty BlossomPicks.call(@source, now: @now)
  end

  test "each tier independently chooses its cheapest qualified candidate" do
    observe(first_seen_at: @now - 7.days, last_seen_at: @now)
    observe(server_type: "cx23", monthly_price: 5.49, first_seen_at: @now - 7.days, last_seen_at: @now)
    observe(server_type: "cpx32", vcpus: 4, memory_bytes: 8.gigabytes, first_seen_at: @now - 7.days, last_seen_at: @now)
    observe(server_type: "cx33", vcpus: 4, memory_bytes: 8.gigabytes, monthly_price: 9.49, first_seen_at: @now - 1.hour, last_seen_at: @now)
    observe(server_type: "cpx42", vcpus: 8, memory_bytes: 16.gigabytes, first_seen_at: @now - 7.days, last_seen_at: @now)
    assert_equal %w[cpx32 cpx42 cx23], BlossomPicks.call(@source, now: @now).keys.map(&:first).sort
  end

  test "DigitalOcean supports all three balanced tiers" do
    @source.update!(provider: "digitalocean")
    [2, 4, 8].each do |cpu|
      observe(server_type: "s-#{cpu}vcpu-#{cpu * 2}gb", vcpus: cpu, memory_bytes: (cpu * 2).gigabytes, currency: "USD", price_basis: "list", first_seen_at: @now - 7.days, last_seen_at: @now)
    end
    assert_equal %w[s-2vcpu-4gb s-4vcpu-8gb s-8vcpu-16gb], BlossomPicks.call(@source, now: @now).keys.map(&:first).sort
  end

  test "incomparable currencies cannot produce a cheapest pick" do
    observe(first_seen_at: @now - 7.days, last_seen_at: @now)
    observe(server_type: "cx23", currency: "USD", monthly_price: 5.49, first_seen_at: @now - 7.days, last_seen_at: @now)
    assert_empty BlossomPicks.call(@source, now: @now)
  end

  test "a candidate must match its claimed capacity tier" do
    observe(server_type: "cpx32", first_seen_at: @now - 7.days, last_seen_at: @now)
    assert_empty BlossomPicks.call(@source, now: @now)
  end

  private

  def observe(**attributes)
    @source.observations.create!(@attrs.merge(attributes))
  end
end
