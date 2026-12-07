class PublicApiController < ActionController::API
  rescue_from RadarQueries::InvalidArguments do |error|
    render json: {error: {code: "invalid_arguments", message: error.message}}, status: :bad_request
  end
  rescue_from ActiveRecord::RecordNotFound do
    render json: {error: {code: "not_found", message: "No public evidence found for this Server size and region."}}, status: :not_found
  end

  def index
    render json: {version: 1, developers: "#{request.base_url}/developers", openapi: "#{request.base_url}/openapi.json", mcp: "#{request.base_url}/mcp",
                  operations: RadarInterface::OPERATIONS.transform_values { |spec| {url: "#{request.base_url}#{spec[:path]}", description: spec[:description]} }}
  end

  def show
    response.headers["Cache-Control"] = "no-store"
    render json: RadarQueries.new(base_url: request.base_url).call(params.fetch(:operation), request.query_parameters)
  end
end
