class CreateAvailabilityEvents < ActiveRecord::Migration[8.1]
  def change
    create_table :availability_events do |t|
      t.jsonb :payload, null: false
      t.jsonb :delivered_urls, default: [], null: false
      t.datetime :expires_at, null: false
      t.datetime :retry_at, null: false
      t.integer :attempts, default: 0, null: false
      t.timestamps
    end
    add_index :availability_events, :retry_at
  end
end
