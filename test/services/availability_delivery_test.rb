require "test_helper"

class AvailabilityDeliveryTest < ActiveSupport::TestCase
  setup do
    @enabled = ENV["RADAR_AVAILABILITY_EVENTS_ENABLED"]
    @targets = ENV["RADAR_AVAILABILITY_TARGETS"]
    ENV["RADAR_AVAILABILITY_EVENTS_ENABLED"] = "true"
    ENV["RADAR_AVAILABILITY_TARGETS"] = JSON.generate([
      {url: "https://dev.example.test/webhooks/radar/availability", token: "disposable-#{"a" * 32}"},
      {url: "https://prod.example.test/webhooks/radar/availability", token: "disposable-#{"b" * 32}"}
    ])
    @source = Source.create!(key: "events-fixture", provider: "hetzner", primary: true, enabled: true)
    @attrs = {region: "fsn1", server_type: "cx23", architecture: "x86", state: "unavailable", vcpus: 2,
              memory_bytes: 4 * 1024**3, monthly_price: 5.49, currency: "EUR", price_basis: "gross"}
  end

  teardown do
    ENV["RADAR_AVAILABILITY_EVENTS_ENABLED"] = @enabled
    ENV["RADAR_AVAILABILITY_TARGETS"] = @targets
  end

  test "only committed availability transitions produce durable hints, without private source identities" do
    ENV["RADAR_AVAILABILITY_TARGETS"] = "[]"
    Collector.new(@source).call { [@attrs] }
    assert_equal 0, AvailabilityEvent.count
    Collector.new(@source).call { [@attrs.merge(state: "available")] }
    assert_equal 1, AvailabilityEvent.count
    event = AvailabilityEvent.first
    assert_equal "cx23", event.payload.fetch("sizes").first.fetch("server_type")
    assert_not_includes event.payload.to_json, @source.key
    Collector.new(@source).call { [@attrs.merge(state: "available")] }
    assert_equal 1, AvailabilityEvent.count
    Collector.new(@source).call { [@attrs.merge(state: "unavailable"), @attrs.merge(server_type: "bad", state: "invalid")] }
    assert_equal 1, AvailabilityEvent.count
  end

  def with_sender(callable)
    original = AvailabilityDelivery.method(:post)
    AvailabilityDelivery.define_singleton_method(:post, callable)
    yield
  ensure
    AvailabilityDelivery.define_singleton_method(:post, original)
  end

  test "retries only the failed destination and expires stale hints" do
    now = Time.current.change(usec: 0)
    travel_to(now) do
      AvailabilityDelivery.record!(provider: "hetzner", sizes: [{region: "fsn1", arch: "x86", server_type: "cx23"}], observed_at: now)
      sent = []
      with_sender(->(target, _) {
        sent << target.fetch("url")
        target.fetch("url").include?("dev.")
      }) do
        AvailabilityDelivery.deliver_pending
      end
      assert_equal 2, sent.size
      assert_equal 1, AvailabilityEvent.first.delivered_urls.size
      travel 20.seconds
      with_sender(->(target, _) {
        sent << target.fetch("url")
        true
      }) { AvailabilityDelivery.deliver_pending }
      assert_equal 3, sent.size
      assert_includes sent.last, "prod."
      assert_equal 0, AvailabilityEvent.count
      AvailabilityDelivery.record!(provider: "hetzner", sizes: [{region: "fsn1", arch: "x86", server_type: "cx23"}], observed_at: now)
      travel 11.minutes
      with_sender(->(*) { flunk "Expired event must never be delivered" }) { AvailabilityDelivery.deliver_pending }
      assert_equal 0, AvailabilityEvent.count
    end
  end

  test "development sends nothing without explicit enablement" do
    ENV.delete("RADAR_AVAILABILITY_EVENTS_ENABLED")
    AvailabilityDelivery.record!(provider: "hetzner", sizes: [@attrs], observed_at: Time.current)
    assert_equal 0, AvailabilityEvent.count
  end

  test "a new collection cadence publishes fresh available evidence without extending older intervals" do
    original = ENV["RADAR_COLLECTION_INTERVAL_SECONDS"]
    ENV["RADAR_AVAILABILITY_TARGETS"] = "[]"
    ENV["RADAR_COLLECTION_INTERVAL_SECONDS"] = "3300"
    Collector.new(@source).call { [@attrs.merge(state: "available")] }
    ENV["RADAR_COLLECTION_INTERVAL_SECONDS"] = "60"
    Collector.new(@source).call { [@attrs.merge(state: "available")] }
    assert_equal 2, AvailabilityEvent.count
    assert_equal [72, 3600], @source.observations.order(:interval_seconds).pluck(:interval_seconds)
  ensure
    ENV["RADAR_COLLECTION_INTERVAL_SECONDS"] = original
  end

  test "enabling notifications publishes current availability once even without a stock transition" do
    ENV["RADAR_AVAILABILITY_TARGETS"] = "[]"
    ENV["RADAR_AVAILABILITY_EVENTS_ENABLED"] = "false"
    Collector.new(@source).call { [@attrs.merge(state: "available")] }
    assert_nil @source.reload.availability_bootstrapped_at
    ENV["RADAR_AVAILABILITY_EVENTS_ENABLED"] = "true"
    2.times { Collector.new(@source).call { [@attrs.merge(state: "available")] } }
    assert_equal 1, AvailabilityEvent.count
    assert_not_nil @source.reload.availability_bootstrapped_at
  end
end
