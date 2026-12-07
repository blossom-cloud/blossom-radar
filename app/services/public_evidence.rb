class PublicEvidence
  MIN_VCPUS = 2
  MIN_MEMORY_GB = 4
  MIN_MEMORY_BYTES = MIN_MEMORY_GB.gigabytes
  DESCRIPTION = "Radar tracks server sizes with at least #{MIN_VCPUS} vCPU and #{MIN_MEMORY_GB} GB memory, matching Blossom’s smallest capacity unit."

  def self.eligible(scope)
    # Decide eligibility from the latest size metadata, then retain its history.
    # Filtering observations first could resurrect an older, larger specification.
    sizes = Observation.from(latest(scope), :observations)
      .where("vcpus >= ? AND memory_bytes >= ?", MIN_VCPUS, MIN_MEMORY_BYTES)
      .select(:server_type, :region)
    scope.where("(observations.server_type, observations.region) IN (#{sizes.to_sql})")
  end

  def self.latest(scope)
    scope.select("DISTINCT ON (server_type, region) observations.*")
      .reorder(:server_type, :region, last_seen_at: :desc, id: :desc)
  end

  def self.rows(scope, window:, now:)
    recent = scope.where("last_seen_at >= ?", now - Timeline::WINDOWS.fetch(window) - 1.hour).order(:first_seen_at).to_a
    (recent + latest(scope).to_a).uniq(&:id).sort_by { |row| [row.last_seen_at, row.id] }
  end
end
