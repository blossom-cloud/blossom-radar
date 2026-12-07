module Providers
  class Digitalocean
    def initialize(client)
      @client = client
    end

    def rows
      regions = @client.list("/v2/regions", "regions")
      @client.list("/v2/sizes", "sizes").flat_map do |size|
        regions.map do |region|
          {region: region.fetch("slug"), server_type: size.fetch("slug"), architecture: "x86",
           vcpus: size.fetch("vcpus"), memory_bytes: size.fetch("memory") * 1024**2,
           monthly_price: size.fetch("price_monthly"), currency: "USD", price_basis: "list", state: state(size, region)}
        end
      end
    end

    private

    def state(size, region)
      # A missing or one-sided listing cannot establish regional supply.
      return "unknown" unless size["regions"].is_a?(Array) && size["regions"].include?(region.fetch("slug"))
      return "unknown" unless region["sizes"].is_a?(Array) && region["sizes"].include?(size.fetch("slug"))
      return "unavailable" if size["available"] == false || region["available"] == false
      return "available" if size["available"] == true && region["available"] == true

      "unknown"
    end
  end
end
