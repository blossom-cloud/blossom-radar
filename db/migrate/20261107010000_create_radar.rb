class CreateRadar < ActiveRecord::Migration[8.1]
  def change
    create_table :sources do |t|
      t.string :key, null: false
      t.string :provider, null: false
      t.boolean :primary, default: false, null: false
      t.boolean :enabled, default: false, null: false
      t.datetime :last_success_at
      t.timestamps
    end
    add_index :sources, :key, unique: true
    add_index :sources, :provider, unique: true, where: '"primary" = true', name: "one_primary_source_per_provider"
    create_table :observations do |t|
      t.references :source, null: false, foreign_key: true
      t.string :region, :server_type, :architecture, :state, null: false
      t.decimal :vcpus, precision: 6, scale: 2
      t.bigint :memory_bytes
      t.decimal :monthly_price, precision: 12, scale: 4
      t.string :currency, :price_basis, :import_key
      t.datetime :first_seen_at, :last_seen_at, null: false
      t.integer :interval_seconds, default: 3600, null: false
      t.timestamps
    end
    add_index :observations, :import_key, unique: true
    add_index :observations, [:source_id, :region, :server_type, :last_seen_at], name: "observation_lookup"
    add_check_constraint :observations, "last_seen_at >= first_seen_at", name: "observation_time_order"
    create_table :collection_runs do |t|
      t.references :source, null: false, foreign_key: true
      t.datetime :started_at, null: false
      t.datetime :completed_at
      t.string :status, null: false
      t.string :error_code
      t.integer :row_count, default: 0, null: false
    end
  end
end
