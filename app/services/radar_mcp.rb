class RadarMcp
  def self.call(env)
    request = Rack::Request.new(env)
    tools = RadarInterface::OPERATIONS.map do |operation, spec|
      MCP::Tool.define(name: operation, title: spec[:title], description: spec[:description],
        input_schema: RadarInterface.input_schema(operation),
        annotations: {read_only_hint: true, destructive_hint: false, idempotent_hint: true, open_world_hint: false}) do |**arguments|
        arguments.delete(:server_context)
        begin
          result = RadarQueries.new(base_url: request.base_url).call(operation, arguments)
          MCP::Tool::Response.new([{type: "text", text: JSON.generate(result)}], structured_content: result)
        rescue RadarQueries::InvalidArguments => error
          MCP::Tool::Response.new([{type: "text", text: error.message}], error: true)
        rescue ActiveRecord::RecordNotFound
          MCP::Tool::Response.new([{type: "text", text: "No public evidence found for this Server size and region."}], error: true)
        end
      end
    end
    server = MCP::Server.new(name: "blossom-radar", title: "Blossom Radar", version: "1.0.0", website_url: "https://radar.blossom88.com",
      instructions: "Read-only cloud supply and pricing evidence for Hetzner and DigitalOcean. #{PublicEvidence::DESCRIPTION} Discover regions, then search sizes. Read availability_basis, freshness and coverage alongside availability. DigitalOcean catalog listings do not establish provisioning success; unknown means Not confirmed and may still be orderable. Compare only matching currencies and price bases. Link evidence_url in answers. Supply is not workload uptime or a guarantee of allocation.", tools: tools)
    hosts = ["radar.blossom88.com"]
    hosts << ENV["RADAR_DEV_HOST"] if Rails.env.development? && ENV["RADAR_DEV_HOST"].present?
    transport = MCP::Server::Transports::StreamableHTTPTransport.new(server, stateless: true, enable_json_response: true,
      serve_subscriptions_listen: false, allowed_hosts: hosts, max_request_bytes: 64 * 1024)
    status, headers, body = transport.call(env)
    [status, headers.merge("cache-control" => "no-store"), body]
  end
end
