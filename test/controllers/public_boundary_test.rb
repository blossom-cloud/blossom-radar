require "test_helper"

class PublicBoundaryTest < ActionDispatch::IntegrationTest
  setup do
    @source = Source.create!(key: "private-source-identity", provider: "hetzner", primary: true, enabled: true, last_success_at: Time.current)
    @source.observations.create!(region: "fsn1", server_type: "cx23", architecture: "x86", state: "available", vcpus: 2, memory_bytes: 4 * 1024**3, monthly_price: 4.5, currency: "EUR", first_seen_at: 1.hour.ago, last_seen_at: Time.current)
    @previous_token = ENV["RADAR_SNAPSHOT_TOKEN"]
    ENV["RADAR_SNAPSHOT_TOKEN"] = "disposable-fixture-token-for-tests-only"
  end

  teardown { ENV["RADAR_SNAPSHOT_TOKEN"] = @previous_token }

  test "snapshot requires exact nonempty bearer credential and is not cacheable" do
    get "/api/v1/snapshot"
    assert_response :unauthorized
    get "/api/v1/snapshot", headers: {"Authorization" => "Bearer wrong"}
    assert_response :unauthorized
    get "/api/v1/snapshot", headers: {"Authorization" => "Bearer #{ENV.fetch("RADAR_SNAPSHOT_TOKEN")}"}
    assert_response :success
    assert_equal "no-store", response.headers["Cache-Control"]
    assert_equal @source.key, response.parsed_body.fetch("sources").first.fetch("key")
    assert_not_includes response.body, ENV.fetch("RADAR_SNAPSHOT_TOKEN")
    ENV["RADAR_SNAPSHOT_TOKEN"] = ""
    get "/api/v1/snapshot", headers: {"Authorization" => "Bearer "}
    assert_response :unauthorized
  end

  test "browser session survives a second page request" do
    previous = ActionController::Base.allow_forgery_protection
    begin
      ActionController::Base.allow_forgery_protection = true
      2.times do
        get "/"
        assert_response :success
      end
    ensure
      ActionController::Base.allow_forgery_protection = previous
    end
  end

  test "stable history link survives a collection outage" do
    @source.observations.update_all(first_seen_at: 40.days.ago, last_seen_at: 39.days.ago)
    get "/history/hetzner/fsn1/cx23?window=24h"
    assert_response :success
    assert_includes response.body, "Unknown"
    assert_includes response.body, "0.0%"
  end

  test "public pages include evidence but never internal source identities" do
    ["/", "/history/hetzner/fsn1/cx23", "/developers", "/?provider=digitalocean"].each do |url|
      get url
      assert_response :success
      assert_not_includes response.body, @source.key
      assert_not_includes response.body, ENV.fetch("RADAR_SNAPSHOT_TOKEN")
    end
  end
end
