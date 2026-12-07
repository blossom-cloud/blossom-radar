class RadarOpenapi
  def self.document(base_url:)
    {
      openapi: "3.1.0", info: {title: "Blossom Radar API", version: "1.0.0", description: "Public, read-only cloud availability and pricing evidence. No account or API key required. #{PublicEvidence::DESCRIPTION}"},
      servers: [{url: base_url}], externalDocs: {url: "#{base_url}/developers"}, security: [],
      paths: RadarInterface::OPERATIONS.to_h do |operation, spec|
        parameters = spec[:properties].map do |name, schema|
          {name: name.to_s, in: "query", required: spec[:required].include?(name.to_s), description: schema[:description], schema: schema}
        end
        [spec[:path], {get: {operationId: operation, summary: spec[:title], description: spec[:description], parameters: parameters,
                             responses: {"200" => {description: "Public evidence. Timestamps are UTC, percentages are 0–100, and unknown availability is null.", content: {"application/json" => {schema: response_schema(operation)}}},
                                         "400" => {description: "Invalid or unknown arguments.", content: {"application/json" => {schema: {"$ref" => "#/components/schemas/Error"}}}},
                                         "404" => {description: "No public evidence for the requested Server size.", content: {"application/json" => {schema: {"$ref" => "#/components/schemas/Error"}}}}}}}]
      end,
      components: {schemas: schemas}
    }
  end

  def self.object(properties)
    {type: "object", properties: properties, required: properties.keys.map(&:to_s), additionalProperties: false}
  end

  def self.response_schema(operation)
    reference = ->(name) { {"$ref" => "#/components/schemas/#{name}"} }
    item = case operation
    when "list_providers" then {type: "array", items: reference.call("Provider")}
    when "list_regions" then {type: "array", items: reference.call("Region")}
    when "search_server_sizes", "get_blossom_picks" then {type: "array", items: reference.call("Server")}
    when "get_availability_history" then object({server: reference.call("Server"), intervals: {type: "array", items: reference.call("Interval")}})
    when "get_data_guide" then reference.call("Guide")
    end
    properties = {version: {type: "integer", const: 1}, generated_at: {type: "string", format: "date-time"}, data: item,
                  links: object({developers: {type: "string", format: "uri"}, data_guide: {type: "string", format: "uri"}})}
    properties[:pagination] = reference.call("Pagination") if RadarInterface::OPERATIONS.fetch(operation)[:properties].key?(:limit)
    object(properties)
  end

  def self.schemas
    text = {type: "string"}
    timestamp = {type: "string", format: "date-time"}
    nullable_text = {type: ["string", "null"]}
    percent = {type: "number", minimum: 0, maximum: 100}
    basis = {type: "string", enum: AvailabilitySignal::BASIS.values, description: "regional_supply is a regional provider signal; catalog_listing is catalog evidence. Neither measures provisioning success."}
    {
      Provider: object({provider: RadarInterface::PROVIDER, name: text, observed_at: {type: ["string", "null"], format: "date-time"}, availability_basis: basis, availability_note: text}),
      Region: object({provider: RadarInterface::PROVIDER, region: text, name: text}),
      Server: object({provider: RadarInterface::PROVIDER, region: text, server_type: text, architecture: {type: "string", enum: %w[x86 arm]},
                      vcpus: {type: "number", minimum: PublicEvidence::MIN_VCPUS}, memory_bytes: {type: "integer", minimum: PublicEvidence::MIN_MEMORY_BYTES}, memory_gb: {type: "number", minimum: PublicEvidence::MIN_MEMORY_GB, description: "Memory in GiB (1024 cubed bytes)."},
                      monthly_price: {type: ["string", "null"], description: "Original monthly decimal quote; may be stale when fresh is false."}, currency: nullable_text, price_basis: nullable_text,
                      state: {type: "string", enum: Observation::STATES}, state_label: text, availability_basis: basis, observed_at: timestamp, fresh: {type: "boolean"}, window: RadarInterface::WINDOW,
                      window_start: timestamp, window_end: timestamp, availability_percent: percent.merge(type: ["number", "null"]), coverage_percent: percent, offered_coverage_percent: percent,
                      evidence_url: {type: "string", format: "uri"}}),
      Interval: object({start: timestamp, finish: timestamp, state: {type: "string", enum: Observation::STATES}, state_label: text}),
      Pagination: object({limit: {type: "integer"}, offset: {type: "integer"}, total: {type: "integer"}, next_offset: {type: ["integer", "null"]}}),
      Guide: object(RadarQueries::GUIDE.transform_values { |value| value.is_a?(Hash) ? object(value.transform_values { text }) : text }),
      Error: object({error: object({code: text, message: text})})
    }
  end
end
