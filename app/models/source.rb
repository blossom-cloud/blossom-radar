class Source < ApplicationRecord
  has_many :observations, dependent: :restrict_with_exception
  has_many :collection_runs, dependent: :restrict_with_exception
  validates :key, presence: true, uniqueness: true
  validates :provider, inclusion: {in: %w[hetzner digitalocean]}
  scope :public_sources, -> { where(primary: true) }
end
