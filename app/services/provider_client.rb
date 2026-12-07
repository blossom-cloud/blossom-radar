require "net/http"
require "json"

class ProviderClient
  class Failure < StandardError; end
  HOSTS = {"hetzner" => "api.hetzner.cloud", "digitalocean" => "api.digitalocean.com"}.freeze

  def initialize(provider, token)
    @host = HOSTS.fetch(provider)
    @token = token
  end

  def list(path, key)
    rows = []
    1.upto(100) do |page|
      uri = URI::HTTPS.build(host: @host, path: path, query: URI.encode_www_form(page: page, per_page: 50))
      request = Net::HTTP::Get.new(uri)
      request["Authorization"] = "Bearer #{@token}"
      response = Net::HTTP.start(uri.host, 443, use_ssl: true, open_timeout: 10, read_timeout: 30, write_timeout: 10) { |http| http.request(request) }
      raise Failure, "provider_http_#{response.code}" unless response.is_a?(Net::HTTPSuccess)
      body = JSON.parse(response.body)
      batch = body.fetch(key)
      raise Failure, "invalid_rows" unless batch.is_a?(Array)
      rows.concat(batch)
      more = body.dig("meta", "pagination", "next_page") || body.dig("links", "pages", "next")
      return rows unless more
    end
    raise Failure, "pagination_limit"
  rescue JSON::ParserError, KeyError
    raise Failure, "invalid_response"
  end
end
