class DevelopersController < ActionController::Base
  layout "application"

  def index
    response.headers["Link"] = '</developers.md>; rel="alternate"; type="text/markdown", </llms.txt>; rel="describedby"'
  end

  def openapi
    render json: RadarOpenapi.document(base_url: request.base_url)
  end

  def llms
    render plain: <<~TEXT
      # Blossom Radar

      > Cloud Server availability and pricing evidence for Hetzner and DigitalOcean.

      #{PublicEvidence::DESCRIPTION}

      Public reads require no account or API key. Supply means provider-reported
      ability to order, not workload uptime or guaranteed allocation. Read freshness
      and coverage alongside availability. Preserve original currency and price basis.

      ## Connect and query

      - [API and MCP guide](#{request.base_url}/developers.md): Connection instructions, queries, filters, pagination and data definitions.
      - [OpenAPI](#{request.base_url}/openapi.json): Complete public REST query and response schemas.
      - [API discovery](#{request.base_url}/api/v1): Available query endpoints.
      - [MCP endpoint](#{request.base_url}/mcp): Read-only Streamable HTTP tools. Connect with an MCP client; this is not an HTML page.
      - [Radar](#{request.base_url}/): Browse sizes, prices, regional comparisons and supply history.
    TEXT
  end

  def markdown
    response.headers["Content-Type"] = "text/markdown; charset=utf-8"
    operations = RadarInterface::OPERATIONS.map do |operation, spec|
      fields = spec[:properties].map do |name, schema|
        required = spec[:required].include?(name.to_s) ? "required" : "optional"
        "- `#{name}` (#{schema[:type]}, #{required}): #{schema[:description]}#{" Values: #{schema[:enum].join(", ")}." if schema[:enum]}#{" Default: #{schema[:default]}." if schema.key?(:default)}"
      end.join("\n")
      "## #{spec[:title]}\n\nMCP tool: `#{operation}`. REST: `GET #{spec[:path]}`.\n\n#{spec[:description]}\n\n#{fields}"
    end.join("\n\n")
    guide = RadarQueries::GUIDE.map { |name, value| "- **#{name}**: #{value.is_a?(Hash) ? value.map { |state, meaning| "#{state}: #{meaning}" }.join(" ") : value}" }.join("\n")
    render plain: <<~TEXT
      # Blossom Radar API and MCP

      Query Hetzner and DigitalOcean Server supply, prices and history.
      Public reads require no account or API key.
      #{PublicEvidence::DESCRIPTION}

      ## Connect MCP

      URL: #{request.base_url}/mcp
      Transport: Streamable HTTP. Tools are read-only.
      Use an MCP client to discover and call the tools below.

      ## Use REST

          curl '#{request.base_url}/api/v1/sizes?provider=hetzner&region=fsn1&min_vcpus=4&min_memory_gb=8&state=available'

      Discover regions before searching sizes. All public API queries are GET requests.
      Responses contain version, generated_at, data and links. Lists and history
      intervals use pagination: limit (1–100, default 50), offset and next_offset.
      Stop when next_offset is null. Follow evidence_url to cite a result.
      History percentages describe the full window, regardless of the interval page.
      Unknown arguments or invalid values return HTTP 400; missing size history
      returns 404. MCP query errors are returned as tool errors.
      Use currency and price_basis with a price limit or price sort.

      #{operations}

      ## Reading the results

      #{guide}

      [OpenAPI schemas](#{request.base_url}/openapi.json)
      [Browse Radar](#{request.base_url}/)
    TEXT
  end
end
