require "json_schemer"

class RadarInterface
  PROVIDER = {type: "string", enum: %w[hetzner digitalocean], description: "Cloud provider."}.freeze
  REGION = {type: "string", minLength: 1, maxLength: 40, pattern: "^[a-z0-9-]+$", description: "Region code from list_regions, such as fsn1 or nyc3."}.freeze
  WINDOW = {type: "string", enum: Timeline::WINDOWS.keys, default: "7d", description: "History window, ending at generated_at."}.freeze
  PAGE = {
    limit: {type: "integer", minimum: 1, maximum: 100, default: 50, description: "Maximum results per page."},
    offset: {type: "integer", minimum: 0, maximum: 1000000, default: 0, description: "Results to skip; follow pagination.next_offset."}
  }.freeze
  SIZE_FILTERS = {
    provider: PROVIDER, region: REGION, window: WINDOW,
    architecture: {type: "string", enum: %w[x86 arm], description: "Omit to include both architectures."},
    q: {type: "string", minLength: 1, maxLength: 60, description: "Case-insensitive Server size name fragment."},
    min_vcpus: {type: "number", exclusiveMinimum: 0, description: "Additional minimum vCPU count. The catalog always requires at least 2 vCPU and 4 GiB memory."},
    min_memory_gb: {type: "number", exclusiveMinimum: 0, description: "Additional minimum memory in GiB (1024 cubed bytes). The catalog always requires at least 2 vCPU and 4 GiB memory."},
    max_monthly_price: {type: "number", minimum: 0, description: "Maximum monthly price; currency and price_basis are required with this filter."},
    currency: {type: "string", pattern: "^[A-Z]{3}$", description: "Original price currency, such as EUR or USD. No currency conversion."},
    price_basis: {type: "string", minLength: 1, maxLength: 60, description: "Price basis returned by Radar, such as gross or list."},
    state: {type: "string", enum: Observation::STATES, description: "Current provider-reported state. DigitalOcean unknown means Not confirmed; catalog listings do not establish provisioning success."},
    min_availability: {type: "number", minimum: 0, maximum: 100, description: "Minimum percent available during observed offered time. Read with coverage."},
    min_coverage: {type: "number", minimum: 0, maximum: 100, description: "Minimum percent of the history window with known evidence."},
    sort: {type: "string", enum: %w[size price availability], default: "size", description: "Sort field. Price sort requires currency and price_basis. Unknown values sort last."},
    direction: {type: "string", enum: %w[asc desc], default: "asc", description: "Sort direction."},
    **PAGE
  }.freeze
  OPERATIONS = {
    "list_providers" => {path: "/api/v1/providers", title: "List providers", description: "List cloud providers covered by Radar and the latest successful observation time.", properties: {}, required: []},
    "list_regions" => {path: "/api/v1/regions", title: "List regions", description: "Discover region codes and names for a provider before searching Server sizes.", properties: {provider: PROVIDER}, required: %w[provider]},
    "search_server_sizes" => {path: "/api/v1/sizes", title: "Search Server sizes", description: "Find Server sizes with at least 2 vCPU and 4 GiB memory in one provider region by capacity, architecture, price, current supply and observed availability. Supply is not workload uptime or an allocation guarantee.", properties: SIZE_FILTERS, required: %w[provider region]},
    "get_availability_history" => {path: "/api/v1/history", title: "Get availability history", description: "Read paginated supply intervals and whole-window availability for one Server size. Unknown gaps are not treated as available or unavailable.", properties: {provider: PROVIDER, region: REGION, server_type: {type: "string", minLength: 1, maxLength: 100, pattern: "^[a-zA-Z0-9._-]+$", description: "Exact Server size name from search_server_sizes."}, window: WINDOW, **PAGE}, required: %w[provider region server_type]},
    "get_blossom_picks" => {path: "/api/v1/picks", title: "Get Blossom picks", description: "Get Radar's x86 recommendations with seven-day supply evidence. An empty result means no pick is available. Use search_server_sizes for the full catalog.", properties: {provider: PROVIDER, region: REGION, **PAGE}, required: %w[provider]},
    "get_data_guide" => {path: "/api/v1/guide", title: "Read the data guide", description: "Explain supply states, freshness, availability, coverage, prices and Blossom picks to interpret Radar results.", properties: {}, required: []}
  }.freeze

  def self.input_schema(operation)
    spec = OPERATIONS.fetch(operation)
    {type: "object", properties: spec[:properties], required: spec[:required], additionalProperties: false}
  end

  def self.arguments(operation, values)
    schema = input_schema(operation)
    normalized = values.to_h.stringify_keys
    schema[:properties].each do |name, property|
      key = name.to_s
      next unless normalized[key].is_a?(String)

      case property[:type]
      when "integer"
        normalized[key] = Integer(normalized[key], 10, exception: false) || normalized[key]
      when "number"
        number = Float(normalized[key], exception: false)
        normalized[key] = number if number&.finite?
      end
    end
    error = JSONSchemer.schema(schema).validate(normalized).first
    if error
      raise RadarQueries::InvalidArguments, "Invalid arguments: #{error.fetch("error")}. See /openapi.json for accepted parameters."
    end
    schema[:properties].each do |name, property|
      normalized[name.to_s] = property[:default] if !normalized.key?(name.to_s) && property.key?(:default)
    end
    normalized.symbolize_keys
  end
end
