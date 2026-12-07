Source.transaction do
  %w[hetzner digitalocean].each do |provider|
    key = ENV["#{provider.upcase}_SOURCE_KEY"]
    next if key.blank?
    source = Source.find_or_initialize_by(key: key)
    source.provider = provider
    source.enabled = true
    source.primary = true unless Source.public_sources.where(provider: provider).exists?
    source.save!
  end
end
