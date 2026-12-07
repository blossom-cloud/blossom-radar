class AvailabilitySignal
  BASIS = {"hetzner" => "regional_supply", "digitalocean" => "catalog_listing"}.freeze
  NOTES = {
    "hetzner" => "Provider-reported regional supply. Availability does not guarantee allocation.",
    "digitalocean" => "DigitalOcean’s API listings can be incomplete. Gaps mean Radar has no confirmed availability data; they do not necessarily mean Droplets were unavailable. In our experience, DigitalOcean Droplets are generally readily available. Use these charts as a guide."
  }.freeze
  LABELS = {"available" => "Available", "unavailable" => "Unavailable", "not_offered" => "Not offered", "unknown" => "Unknown"}.freeze
  DIGITALOCEAN_LABELS = LABELS.merge("available" => "Reported available", "unavailable" => "Reported unavailable", "unknown" => "Not confirmed").freeze
  DIGITALOCEAN_HISTORY_LABELS = LABELS.merge("available" => "Recorded available", "unavailable" => "Recorded unavailable", "unknown" => "Not confirmed").freeze

  def self.label(provider, state)
    ((provider == "digitalocean") ? DIGITALOCEAN_LABELS : LABELS).fetch(state)
  end

  def self.history_label(provider, state)
    ((provider == "digitalocean") ? DIGITALOCEAN_HISTORY_LABELS : LABELS).fetch(state)
  end
end
