require "action_controller/open_api/test_helper"

RSpec::Matchers.define :conform_to_openapi_schema do
  # Do not rescue here: an error other than a mismatch is a bug, not a failed match.
  match do |response|
    @failure_message = ActionController::OpenApi::TestHelper::Assertion.new(response).failure_message
    @failure_message.nil?
  end

  failure_message { @failure_message }
end

RSpec.configure do |config|
  config.include ActionController::OpenApi::TestHelper, type: :request
end
