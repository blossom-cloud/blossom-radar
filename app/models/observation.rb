class Observation < ApplicationRecord
  belongs_to :source
  STATES = %w[available unavailable not_offered unknown].freeze
  FRESHNESS_WINDOW = 2.hours
  validates :region, :server_type, :architecture, :first_seen_at, :last_seen_at, presence: true
  validates :state, inclusion: {in: STATES}
  validates :interval_seconds, numericality: {greater_than: 0, less_than_or_equal_to: 3600}

  validates :architecture, inclusion: {in: %w[x86 arm]}
  validates :vcpus, :memory_bytes, numericality: {greater_than: 0}
  validates :monthly_price, numericality: {greater_than_or_equal_to: 0}, allow_nil: true

  def current_state(now: Time.current)
    fresh?(now: now) ? state : "unknown"
  end

  def fresh?(now: Time.current)
    now.between?(last_seen_at, fresh_until)
  end

  def fresh_until
    last_seen_at + FRESHNESS_WINDOW
  end
end
