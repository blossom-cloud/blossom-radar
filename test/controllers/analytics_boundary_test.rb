require "test_helper"

class AnalyticsBoundaryTest < ActionDispatch::IntegrationTest
  test "only the production public hostname includes analytics" do
    previous = Rails.env
    Rails.env = "production"
    host! "radar.blossom88.com"
    get "/"
    assert_response :success
    assert_select 'script[src="https://analytics.blossom88.com/script.js"][data-domains="radar.blossom88.com"][data-exclude-search="true"][data-exclude-hash="true"]', count: 1
    assert_includes response.headers.fetch("Content-Security-Policy"), "script-src 'self' https://analytics.blossom88.com"
    assert_includes response.headers.fetch("Content-Security-Policy"), "connect-src 'self' https://analytics.blossom88.com"

    ["localhost", "radar-preview.example.com"].each do |hostname|
      host! hostname
      get "/"
      assert_response :success
      assert_select "script[data-website-id]", count: 0
      assert_no_match(/radarAnalyticsBeforeSend/, response.body)
    end
  ensure
    Rails.env = previous
  end

  test "non-production omits tracking even on the public hostname" do
    host! "radar.blossom88.com"
    get "/"
    assert_response :success
    assert_select "script[data-website-id]", count: 0
  end
end
