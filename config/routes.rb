Rails.application.routes.draw do
  get "up" => "rails/health#show", :as => :rails_health_check
  root "radar#index"
  get "history/:provider/:region/:server_type" => "radar#show", :as => :history
  get "methodology", to: redirect("/developers#reading-results", status: 301)
  get "developers.md" => "developers#markdown", :as => :developers_markdown
  get "developers" => "developers#index", :as => :developers
  get "openapi.json" => "developers#openapi", :as => :openapi
  get "llms.txt" => "developers#llms"
  get "api", to: redirect("/developers")
  get "api/v1" => "public_api#index"
  RadarInterface::OPERATIONS.each do |operation, spec|
    get spec[:path], to: "public_api#show", defaults: {operation: operation}
  end
  match "mcp", to: ->(env) { RadarMcp.call(env) }, via: :all
  get "api/v1/snapshot" => "snapshots#show"
end
