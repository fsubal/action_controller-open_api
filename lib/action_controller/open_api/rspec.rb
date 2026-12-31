require "action_controller/open_api/test_helper"

# @!parse
#   module RSpec
#     # Where RSpec has its matchers.
#     module Matchers
#       # Passes if the response matches the schema of the action that rendered it. It checks the
#       # same as {ActionController::OpenApi::TestHelper#assert_response_conforms_to_openapi_schema}.
#       #
#       # To use it, `require "action_controller/open_api/rspec"` in `spec/rails_helper.rb`.
#       #
#       # @example
#       #   get "/items/1"
#       #   expect(response).to conform_to_openapi_schema
#       def conform_to_openapi_schema; end
#     end
#   end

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
