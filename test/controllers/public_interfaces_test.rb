require "test_helper"

class PublicInterfacesTest < ActionDispatch::IntegrationTest
  setup do
    host! "radar.blossom88.com"
    @now = Time.utc(2026, 11, 17, 12)
    travel_to @now
    @source = Source.create!(key: "private-primary-identity", provider: "hetzner", primary: true, enabled: true, last_success_at: @now)
    @other = Source.create!(key: "private-other-identity", provider: "hetzner", primary: false, enabled: true, last_success_at: @now)
    @source.observations.create!(observation("cpx22", first_seen_at: 8.days.ago))
    @source.observations.create!(observation("cx23", state: "unavailable", monthly_price: "5.4900", first_seen_at: 8.days.ago))
    @source.observations.create!(observation("stale", first_seen_at: 40.days.ago, last_seen_at: 39.days.ago))
    @other.observations.create!(observation("private-size", region: "private-region"))
  end

  teardown { travel_back }

  test "public discovery and data never publish unselected sources or private identities" do
    paths = ["/api/v1", "/api/v1/providers", "/api/v1/regions?provider=hetzner", "/api/v1/sizes?provider=hetzner&region=fsn1",
      "/api/v1/history?provider=hetzner&region=fsn1&server_type=cpx22", "/api/v1/picks?provider=hetzner", "/api/v1/guide", "/openapi.json", "/llms.txt", "/developers.md", "/developers"]
    paths.each do |path|
      get path
      assert_response :success, path
      [@source.key, @other.key, "private-size", "private-region", "RADAR_SNAPSHOT_TOKEN"].each { |value| assert_not_includes response.body, value, path }
    end
    get "/api/v1/snapshot"
    assert_response :unauthorized
    get "/api/v1/history", params: {provider: "hetzner", region: "private-region", server_type: "private-size"}
    assert_response :not_found
  end

  test "search exposes precise prices, freshness, evidence links and whole-window coverage" do
    get "/api/v1/sizes", params: {provider: "hetzner", region: "fsn1", sort: "price", currency: "EUR", price_basis: "gross"}
    assert_response :success
    assert_equal %w[cx23 cpx22 stale], response.parsed_body.fetch("data").map { |row| row.fetch("server_type") }
    rows = response.parsed_body.fetch("data").index_by { |row| row.fetch("server_type") }
    assert_equal "5.49", rows.fetch("cx23").fetch("monthly_price")
    assert_equal 100, rows.fetch("cpx22").fetch("availability_percent")
    assert_equal 100, rows.fetch("cpx22").fetch("coverage_percent")
    stale = rows.fetch("stale")
    assert_equal "unknown", stale.fetch("state")
    assert_equal false, stale.fetch("fresh")
    assert_nil stale.fetch("availability_percent")
    assert_equal 0, stale.fetch("coverage_percent")
    assert_equal "http://radar.blossom88.com/history/hetzner/fsn1/stale?window=7d", stale.fetch("evidence_url")
    assert_equal "no-store", response.headers["Cache-Control"]
  end

  test "unknown or invalid arguments and incomparable price filters fail clearly" do
    [{provider: "aws"}, {limit: 101}, {limit: "1.5"}, {offset: -1}, {window: "forever"}, {min_coverage: 101}, {min_vcpus: "NaN"}, {min_memory_gb: []}, {source: @other.key}, {sort: "price"}, {max_monthly_price: 10}, {currency: "eur"}].each do |invalid|
      get "/api/v1/sizes", params: {provider: "hetzner", region: "fsn1"}.merge(invalid)
      assert_response :bad_request, invalid.inspect
      assert_equal "invalid_arguments", response.parsed_body.dig("error", "code")
    end
    get "/api/v1/sizes", params: {provider: "hetzner"}
    assert_response :bad_request
  end

  test "filters and pagination preserve exact matches and deterministic ordering" do
    get "/api/v1/sizes", params: {provider: "hetzner", region: "fsn1", state: "available", min_vcpus: 2, min_memory_gb: 4, min_availability: 99, min_coverage: 99}
    assert_equal ["cpx22"], response.parsed_body.fetch("data").map { |row| row.fetch("server_type") }
    get "/api/v1/sizes", params: {provider: "hetzner", region: "fsn1", limit: 1}
    first = response.parsed_body
    get "/api/v1/sizes", params: {provider: "hetzner", region: "fsn1", limit: 1, offset: first.dig("pagination", "next_offset")}
    assert_not_equal first.fetch("data").first, response.parsed_body.fetch("data").first
    assert_equal 3, response.parsed_body.dig("pagination", "total")
  end

  test "history includes unknown gaps and paginates intervals without changing its summary" do
    @source.observations.where(server_type: "cpx22").delete_all
    @source.observations.create!(observation("cpx22", first_seen_at: 2.hours.ago, last_seen_at: 2.hours.ago))
    @source.observations.create!(observation("cpx22", state: "unavailable", first_seen_at: 1.hour.ago, last_seen_at: 1.hour.ago))
    get "/api/v1/history", params: {provider: "hetzner", region: "fsn1", server_type: "cpx22", window: "24h", limit: 100}
    whole = response.parsed_body.fetch("data")
    assert_includes whole.fetch("intervals").map { |span| span.fetch("state") }, "unknown"
    assert_in_delta 50, whole.dig("server", "availability_percent"), 0.001
    assert_in_delta 120.0 / 86400 * 100, whole.dig("server", "coverage_percent"), 0.001
    get "/api/v1/history", params: {provider: "hetzner", region: "fsn1", server_type: "cpx22", window: "24h", limit: 1}
    assert_equal whole.fetch("server"), response.parsed_body.dig("data", "server")
    assert_equal 1, response.parsed_body.dig("data", "intervals").length
    assert_equal 1, response.parsed_body.dig("pagination", "next_offset")
  end

  test "published OpenAPI schemas describe actual responses for every public operation" do
    document = RadarOpenapi.document(base_url: "http://radar.blossom88.com").deep_stringify_keys
    RadarInterface::OPERATIONS.each do |operation, spec|
      args = {provider: "hetzner", region: "fsn1", server_type: "cpx22"}.slice(*spec[:required].map(&:to_sym))
      get spec[:path], params: args
      assert_response :success
      schema = document.fetch("paths").fetch(spec[:path]).dig("get", "responses", "200", "content", "application/json", "schema")
      validator = JSONSchemer.schema(schema.merge("components" => document.fetch("components")))
      assert_empty validator.validate(response.parsed_body).to_a, operation
    end
  end

  test "MCP negotiates, discovers read-only tools and returns the same evidence as REST" do
    rpc("initialize", {protocolVersion: "2025-11-25", capabilities: {}, clientInfo: {name: "radar-test", version: "1"}})
    assert_response :success
    assert_equal "2025-11-25", response.parsed_body.dig("result", "protocolVersion")
    assert_nil response.headers["Mcp-Session-Id"]
    post "/mcp", params: {jsonrpc: "2.0", method: "notifications/initialized"}.to_json, headers: rpc_headers
    assert_response :accepted
    rpc("tools/list")
    tools = response.parsed_body.dig("result", "tools")
    assert_equal RadarInterface::OPERATIONS.keys.sort, tools.map { |tool| tool.fetch("name") }.sort
    assert tools.all? { |tool| tool.dig("annotations", "readOnlyHint") }
    args = {provider: "hetzner", region: "fsn1"}
    get "/api/v1/sizes", params: args
    expected = response.parsed_body
    rpc("tools/call", {name: "search_server_sizes", arguments: args})
    assert_response :success
    assert_equal false, response.parsed_body.dig("result", "isError")
    assert_equal expected, response.parsed_body.dig("result", "structuredContent")
    assert_not_includes response.body, @source.key
    assert_not_includes response.body, @other.key
  end

  test "MCP rejects foreign origins, invalid input, malformed JSON and oversized bodies" do
    post "/mcp", params: {jsonrpc: "2.0", id: 1, method: "tools/list"}.to_json, headers: rpc_headers.merge("Origin" => "https://untrusted.example")
    assert_response :forbidden
    post "/mcp", params: "{", headers: rpc_headers
    assert_response :bad_request
    post "/mcp", params: " " * (64 * 1024 + 1), headers: rpc_headers
    assert_response 413
    rpc("tools/call", {name: "search_server_sizes", arguments: {provider: "hetzner", region: "fsn1", sort: "price"}})
    assert_equal true, response.parsed_body.dig("result", "isError")
    rpc("tools/call", {name: "get_availability_history", arguments: {provider: "hetzner", region: "private-region", server_type: "private-size"}})
    assert_equal true, response.parsed_body.dig("result", "isError")
    get "/mcp", headers: {"Accept" => "text/event-stream"}
    assert_response :method_not_allowed
    delete "/mcp"
    assert_response :success
  end

  test "developer discovery replaces methodology without publishing the selection recipe" do
    get "/methodology"
    assert_redirected_to "http://radar.blossom88.com/developers#reading-results"
    get "/developers"
    assert_select "nav a[href='/developers']", "API & MCP"
    assert_select "#reading-results"
    %w[MIN_COVERAGE RADAR_EXTRA_SOURCES collectors outbox 95% 80%].each { |internal| assert_not_includes response.body, internal }
    get "/llms.txt"
    assert_includes response.body, "http://radar.blossom88.com/developers.md"
    get "/developers.md"
    assert_match %r{text/markdown}, response.content_type
    assert_includes response.body, "search_server_sizes"
  end

  test "DigitalOcean JSON and MCP distinguish catalog signals and keep unknown machine states stable" do
    source = Source.create!(key: "private-do-interface", provider: "digitalocean", primary: true, enabled: true, last_success_at: @now)
    source.observations.create!(observation("s-2vcpu-4gb", region: "nyc3", state: "unknown"))
    get "/api/v1/providers"
    provider = response.parsed_body.fetch("data").find { |item| item.fetch("provider") == "digitalocean" }
    assert_equal "catalog_listing", provider.fetch("availability_basis")
    assert_includes provider.fetch("availability_note"), "do not necessarily mean Droplets were unavailable"
    args = {provider: "digitalocean", region: "nyc3"}
    get "/api/v1/sizes", params: args
    expected = response.parsed_body
    row = expected.fetch("data").first
    assert_equal "unknown", row.fetch("state")
    assert_equal "Not confirmed", row.fetch("state_label")
    assert_equal "catalog_listing", row.fetch("availability_basis")
    assert_nil row.fetch("availability_percent")
    rpc("tools/call", {name: "search_server_sizes", arguments: args})
    assert_equal expected, response.parsed_body.dig("result", "structuredContent")
    assert_not_includes response.body, source.key
    get "/api/v1/history", params: args.merge(server_type: "s-2vcpu-4gb")
    assert_equal "Not confirmed", response.parsed_body.dig("data", "intervals", 0, "state_label")
    legacy = source.observations.create!(observation("legacy-size", region: "nyc3", state: "unavailable", first_seen_at: 20.days.ago, last_seen_at: 19.days.ago, import_key: "legacy-do-omission"))
    get "/api/v1/history", params: args.merge(server_type: "legacy-size", window: "30d")
    unavailable = response.parsed_body.dig("data", "intervals").find { |span| span.fetch("state") == "unavailable" }
    assert_equal "Recorded unavailable", unavailable.fetch("state_label")
    assert_equal "Not confirmed", response.parsed_body.dig("data", "server", "state_label")
    assert_equal "unavailable", legacy.reload.state
    get "/history/digitalocean/nyc3/legacy-size?window=30d"
    assert_select ".timeline button.unavailable[data-label='Recorded unavailable']"
  end

  private

  def observation(name, **attributes)
    {server_type: name, region: "fsn1", architecture: "x86", state: "available", vcpus: 2, memory_bytes: 4.gigabytes,
     monthly_price: "19.4900", currency: "EUR", price_basis: "gross", first_seen_at: @now, last_seen_at: @now, interval_seconds: 60}.merge(attributes)
  end

  def rpc_headers
    {"Content-Type" => "application/json", "Accept" => "application/json, text/event-stream", "MCP-Protocol-Version" => "2025-11-25"}
  end

  def rpc(method, params = {})
    post "/mcp", params: {jsonrpc: "2.0", id: 1, method: method, params: params}.to_json, headers: rpc_headers
  end
end
