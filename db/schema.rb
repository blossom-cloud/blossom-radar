# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_11_16_225100) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "availability_events", force: :cascade do |t|
    t.integer "attempts", default: 0, null: false
    t.datetime "created_at", null: false
    t.jsonb "delivered_urls", default: [], null: false
    t.datetime "expires_at", null: false
    t.jsonb "payload", null: false
    t.datetime "retry_at", null: false
    t.datetime "updated_at", null: false
    t.index ["retry_at"], name: "index_availability_events_on_retry_at"
  end

  create_table "collection_runs", force: :cascade do |t|
    t.datetime "completed_at"
    t.string "error_code"
    t.integer "row_count", default: 0, null: false
    t.bigint "source_id", null: false
    t.datetime "started_at", null: false
    t.string "status", null: false
    t.index ["source_id"], name: "index_collection_runs_on_source_id"
  end

  create_table "observations", force: :cascade do |t|
    t.string "architecture", null: false
    t.datetime "created_at", null: false
    t.string "currency"
    t.datetime "first_seen_at", null: false
    t.string "import_key"
    t.integer "interval_seconds", default: 3600, null: false
    t.datetime "last_seen_at", null: false
    t.bigint "memory_bytes"
    t.decimal "monthly_price", precision: 12, scale: 4
    t.string "price_basis"
    t.string "region", null: false
    t.string "server_type", null: false
    t.bigint "source_id", null: false
    t.string "state", null: false
    t.datetime "updated_at", null: false
    t.decimal "vcpus", precision: 6, scale: 2
    t.index ["import_key"], name: "index_observations_on_import_key", unique: true
    t.index ["source_id", "region", "server_type", "last_seen_at"], name: "observation_lookup"
    t.index ["source_id"], name: "index_observations_on_source_id"
    t.check_constraint "last_seen_at >= first_seen_at", name: "observation_time_order"
  end

  create_table "sources", force: :cascade do |t|
    t.datetime "availability_bootstrapped_at"
    t.datetime "created_at", null: false
    t.boolean "enabled", default: false, null: false
    t.string "key", null: false
    t.datetime "last_success_at"
    t.boolean "primary", default: false, null: false
    t.string "provider", null: false
    t.datetime "updated_at", null: false
    t.index ["key"], name: "index_sources_on_key", unique: true
    t.index ["provider"], name: "one_primary_source_per_provider", unique: true, where: "(\"primary\" = true)"
  end

  add_foreign_key "collection_runs", "sources"
  add_foreign_key "observations", "sources"
end
