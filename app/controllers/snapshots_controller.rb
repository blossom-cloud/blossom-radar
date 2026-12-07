class SnapshotsController < ActionController::API
  def show
    expected = ENV["RADAR_SNAPSHOT_TOKEN"].to_s
    supplied = request.authorization.to_s.delete_prefix("Bearer ")
    unless request.authorization.to_s.start_with?("Bearer ") && expected.length >= 32 && ActiveSupport::SecurityUtils.secure_compare(supplied, expected)
      head :unauthorized
      return
    end
    response.headers["Cache-Control"] = "no-store"
    # One SQL statement gives source timestamps and rows the same MVCC snapshot.
    # A concurrent collector cannot mix new rows with an old source timestamp.
    rows = Observation.joins(:source).where(sources: {enabled: true}).where.not(sources: {last_success_at: nil})
      .select("DISTINCT ON (sources.id, observations.region, observations.server_type) observations.*, sources.key AS source_key, sources.provider AS source_provider, sources.last_success_at AS source_observed_at")
      .order("sources.id, observations.region, observations.server_type, observations.last_seen_at DESC, observations.id DESC").to_a
    sources = rows.group_by(&:source_id).values.map do |observations|
      source = observations.first
      {key: source.source_key, provider: source.source_provider, observed_at: source.source_observed_at,
       observations: observations.map { |row| row.attributes.slice("region", "server_type", "architecture", "state", "vcpus", "memory_bytes", "monthly_price", "currency", "price_basis", "first_seen_at", "last_seen_at") }}
    end
    render json: {version: 1, generated_at: Time.current, sources: sources}
  end
end
