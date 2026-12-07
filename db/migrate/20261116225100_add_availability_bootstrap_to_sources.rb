class AddAvailabilityBootstrapToSources < ActiveRecord::Migration[8.1]
  def change
    add_column :sources, :availability_bootstrapped_at, :datetime
  end
end
