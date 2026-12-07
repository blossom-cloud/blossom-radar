require "test_helper"

class PublicCapacityTest < ActionDispatch::IntegrationTest
  setup do
    host! "radar.blossom88.com"
    @now = Time.current.change(usec: 0)
    travel_to @now
    @sources = %w[hetzner digitalocean].map do |provider|
      source = Source.create!(key: "capacity-#{provider}", provider: provider, primary: true, enabled: true, last_success_at: @now)
      observe(source, "minimum", first_seen_at: 8.days.ago)
      observe(source, "minimum", vcpus: 1, memory_bytes: 2.gigabytes, first_seen_at: 1.day.ago, last_seen_at: 12.hours.ago)
      observe(source, "larger", vcpus: 4, memory_bytes: 8.gigabytes, architecture: "arm")
      observe(source, "cpu-small", vcpus: 1, memory_bytes: 8.gigabytes)
      observe(source, "memory-small", vcpus: 4, memory_bytes: 2.gigabytes)
      observe(source, "byte-below", memory_bytes: 4.gigabytes - 1)
      observe(source, "small-only-region", region: "small-only", vcpus: 1)
      observe(source, "changed", vcpus: 4, memory_bytes: 8.gigabytes, first_seen_at: 2.days.ago, last_seen_at: 1.day.ago)
      observe(source, "changed", vcpus: 1)
      source
    end
  end

  teardown { travel_back }

  test "public pages exclude undersized servers even through filters or direct history URLs" do
    @sources.each do |source|
      ["bars", "compare"].each do |view|
        get "/", params: {provider: source.provider, view: view, architecture: "all", not_offered: 1, cpu: 1, memory: 1}
        assert_response :success
        assert_includes response.body, PublicEvidence::DESCRIPTION
        assert_select "[data-filter-table] tbody tr[data-name=minimum][data-vcpus='2.0'][data-memory='4.0']", 1
        %w[cpu-small memory-small byte-below changed small-only-region].each { |name| assert_select "[data-filter-table] tbody tr[data-name='#{name}']", 0 }
        assert_select "select[name=region] option[value='small-only']", 0
      end
      %w[cpu-small memory-small byte-below changed].each do |name|
        get "/history/#{source.provider}/fsn1/#{name}"
        assert_response :not_found
      end
      get "/history/#{source.provider}/fsn1/minimum"
      assert_response :success
    end
  end

  test "REST and MCP enforce both minimums before filters pagination and region discovery" do
    @sources.each do |source|
      args = {provider: source.provider, region: "fsn1", min_vcpus: 1, min_memory_gb: 1}
      get "/api/v1/sizes", params: args.merge(limit: 1)
      assert_response :success
      assert_equal ["minimum"], response.parsed_body.fetch("data").map { |row| row.fetch("server_type") }
      assert_equal 2, response.parsed_body.dig("pagination", "total")
      get "/api/v1/sizes", params: args
      expected = response.parsed_body
      assert_equal %w[minimum larger], expected.fetch("data").map { |row| row.fetch("server_type") }
      rpc("search_server_sizes", args)
      assert_equal expected, response.parsed_body.dig("result", "structuredContent")
      get "/api/v1/sizes", params: args.merge(min_memory_gb: 8)
      assert_equal ["larger"], response.parsed_body.fetch("data").map { |row| row.fetch("server_type") }
      get "/api/v1/regions", params: {provider: source.provider}
      assert_equal ["fsn1"], response.parsed_body.fetch("data").map { |row| row.fetch("region") }
      rpc("list_regions", {provider: source.provider})
      assert_equal ["fsn1"], response.parsed_body.dig("result", "structuredContent", "data").map { |row| row.fetch("region") }
      %w[cpu-small memory-small byte-below changed].each do |name|
        history_args = {provider: source.provider, region: "fsn1", server_type: name}
        get "/api/v1/history", params: history_args
        assert_response :not_found
        rpc("get_availability_history", history_args)
        assert_equal true, response.parsed_body.dig("result", "isError")
      end
    end
  end

  test "public scope leaves raw history and the private snapshot intact" do
    token = "capacity-test-private-token-00000000"
    previous = ENV["RADAR_SNAPSHOT_TOKEN"]
    ENV["RADAR_SNAPSHOT_TOKEN"] = token
    assert_no_difference "Observation.count" do
      get "/api/v1/sizes", params: {provider: "hetzner", region: "fsn1"}
    end
    get "/api/v1/snapshot", headers: {"Authorization" => "Bearer #{token}"}
    assert_response :success
    response.parsed_body.fetch("sources").each do |source|
      assert_includes source.fetch("observations").map { |row| row.fetch("server_type") }, "cpu-small"
      assert_includes source.fetch("observations").map { |row| row.fetch("server_type") }, "memory-small"
    end
  ensure
    ENV["RADAR_SNAPSHOT_TOKEN"] = previous
  end

  private

  def observe(source, name, **attributes)
    source.observations.create!({server_type: name, region: "fsn1", architecture: "x86", vcpus: 2, memory_bytes: 4.gigabytes,
                                 state: "available", monthly_price: 10, currency: "EUR", price_basis: "gross", first_seen_at: @now, last_seen_at: @now}.merge(attributes))
  end

  def rpc(name, arguments)
    post "/mcp", params: {jsonrpc: "2.0", id: 1, method: "tools/call", params: {name: name, arguments: arguments}}.to_json,
      headers: {"Content-Type" => "application/json", "Accept" => "application/json, text/event-stream", "MCP-Protocol-Version" => "2025-11-25"}
    assert_response :success
  end
end
