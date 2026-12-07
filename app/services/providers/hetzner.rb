module Providers
  class Hetzner
    def initialize(client)
      @client = client
    end

    def rows
      @client.list("/v1/server_types", "server_types").flat_map do |size|
        size.fetch("locations").filter_map do |location|
          next unless location["name"].present?
          price = size.fetch("prices").find { |p| p.fetch("location") == location.fetch("name") }
          retired_at = location.dig("deprecation", "unavailable_after")
          state = if retired_at && Time.iso8601(retired_at) <= Time.current
            "not_offered"
          elsif location["available"] == true
            "available"
          elsif location["available"] == false
            "unavailable"
          else
            "unknown"
          end
          {region: location.fetch("name"), server_type: size.fetch("name"), architecture: size.fetch("architecture"),
           vcpus: size.fetch("cores"), memory_bytes: (size.fetch("memory").to_f * 1024**3).to_i,
           monthly_price: price&.dig("price_monthly", "gross"), currency: "EUR", price_basis: "gross", state: state}
        end
      end
    end
  end
end
