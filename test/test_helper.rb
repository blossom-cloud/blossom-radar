ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
raise "Tests require a dedicated test database" unless ApplicationRecord.connection_db_config.database.end_with?("_test")
require "rails/test_help"

module ActiveSupport
  class TestCase
    # Run tests in parallel with specified workers
    parallelize(workers: 1)

    # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
    fixtures :all

    # Add more helper methods to be used by all tests here...
  end
end
