require "json"

class HistoryImport
  def self.call(path)
    data = JSON.parse(File.read(path))
    raise ArgumentError, "unsupported archive" unless data.fetch("version") == 1
    Source.transaction do
      sources = data.fetch("sources").to_h do |row|
        source = Source.find_or_initialize_by(key: row.fetch("key"))
        raise ArgumentError, "source provider changed" if source.persisted? && source.provider != row.fetch("provider")
        source.provider = row.fetch("provider")
        source.save!
        [source.key, source]
      end
      data.fetch("observations").each_slice(500) do |batch|
        rows = batch.map do |row|
          raise ArgumentError, "invalid availability" unless [true, false].include?(row.fetch("available"))
          attrs = row.slice("region", "server_type", "architecture", "vcpus", "memory_bytes", "monthly_price", "currency", "first_seen_at", "last_seen_at")
          attrs.merge("source_id" => sources.fetch(row.fetch("source_key")).id,
            "architecture" => row.fetch("arch"),
            "state" => row.fetch("available") ? "available" : "unavailable",
            "price_basis" => (row.fetch("provider_name") == "hetzner") ? "gross" : "list",
            "import_key" => "platform:#{row.fetch("legacy_id")}", "interval_seconds" => 3600)
        end
        rows.each do |attrs|
          candidate = Observation.new(attrs)
          candidate.validate!
          existing = Observation.find_by(import_key: attrs.fetch("import_key"))
          next unless existing
          immutable = %w[source_id region server_type architecture state vcpus memory_bytes monthly_price currency price_basis first_seen_at]
          raise ArgumentError, "archive identity changed" unless immutable.all? { |key| existing[key] == candidate[key] }
        end
        Observation.upsert_all(rows, unique_by: :import_key, on_duplicate: Arel.sql("last_seen_at = GREATEST(observations.last_seen_at, EXCLUDED.last_seen_at), updated_at = CURRENT_TIMESTAMP"))
      end
      sources.each_value do |source|
        source.update!(last_success_at: [source.last_success_at, source.observations.maximum(:last_seen_at)].compact.max)
      end
    end
    data.fetch("observations").length
  end
end
