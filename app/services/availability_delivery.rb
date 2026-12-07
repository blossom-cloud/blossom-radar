require "net/http"
require "openssl"
require "timeout"

# Durable, expiring hints to explicitly configured Platform destinations.
# Development sends nothing by default. Tokens are never stored in the outbox.
class AvailabilityDelivery
  def self.enabled?
    ENV["RADAR_AVAILABILITY_EVENTS_ENABLED"] == "true"
  end

  def self.record!(provider:, sizes:, observed_at:)
    return unless enabled? && sizes.any?

    sizes.uniq.each_slice(500) do |batch|
      AvailabilityEvent.create!(payload: {version: 1, id: SecureRandom.uuid, provider: provider,
                                          observed_at: observed_at.iso8601, sizes: batch}, expires_at: observed_at + 10.minutes, retry_at: observed_at)
    end
  end

  def self.deliver_pending
    return unless enabled?

    targets = JSON.parse(ENV.fetch("RADAR_AVAILABILITY_TARGETS", "[]"))
    raise ArgumentError, "Invalid Radar event destinations" unless targets.is_a?(Array) && targets.size <= 2 && targets.all? do |target|
      target.is_a?(Hash) && target["token"].is_a?(String) && target["token"].length >= 32 &&
        target["url"].is_a?(String) && URI(target["url"]).is_a?(URI::HTTPS) &&
        URI(target["url"]).userinfo.nil? && URI(target["url"]).query.nil? && URI(target["url"]).fragment.nil?
    end
    AvailabilityEvent.where("expires_at < ?", Time.current).delete_all
    AvailabilityEvent.where("retry_at <= ?", Time.current).order(:id).limit(20).each do |event|
      event.with_lock do
        next if event.retry_at > Time.current
        body = JSON.generate(event.payload)
        delivered = event.delivered_urls.dup
        targets.each do |target|
          next if delivered.include?(target.fetch("url"))

          if post(target, body)
            delivered << target.fetch("url")
            Rails.logger.info("Radar availability delivered event=#{event.payload.fetch("id")} destination=#{URI(target.fetch("url")).host}")
          end
        end
        if targets.any? && targets.all? { |target| delivered.include?(target.fetch("url")) }
          event.destroy!
        else
          event.update!(delivered_urls: delivered, attempts: event.attempts + 1,
            retry_at: Time.current + [15 * (2**[event.attempts, 4].min), 120].min.seconds)
        end
      end
    end
  rescue JSON::ParserError, URI::InvalidURIError, ArgumentError
    Rails.logger.warn("Radar event destination configuration is invalid")
  end

  def self.post(target, body)
    uri = URI(target.fetch("url"))
    request = Net::HTTP::Post.new(uri)
    request["Content-Type"] = "application/json"
    request["User-Agent"] = "Blossom-Radar/1.0"
    request["X-Radar-Signature"] = OpenSSL::HMAC.hexdigest("SHA256", target.fetch("token"), body)
    request.body = body
    response = Timeout.timeout(8) do
      Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 2, read_timeout: 3, write_timeout: 3) do |http|
        http.max_retries = 0
        http.request(request)
      end
    end
    response.is_a?(Net::HTTPSuccess)
  rescue => error
    Rails.logger.warn("Radar event delivery deferred: #{error.class}")
    false
  end
end
