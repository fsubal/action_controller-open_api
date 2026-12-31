class ApplicationController < ActionController::Base
  skip_forgery_protection

  rescue_from ActionController::OpenApi::RequestValidationError do |e|
    render json: { errors: e.validation_errors }, status: :bad_request
  end
end
