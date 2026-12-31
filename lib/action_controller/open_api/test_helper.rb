require "action_controller/open_api/test_helper/assertion"

module ActionController
  module OpenApi
    # An assertion for Minitest and RSpec, to check responses in tests.
    #
    # `require "action_controller/open_api/rspec"` includes this in request specs, and adds the
    # matcher {RSpec::Matchers#conform_to_openapi_schema}.
    #
    # @example Minitest
    #   require "action_controller/open_api/test_helper"
    #
    #   class ItemsTest < ActionDispatch::IntegrationTest
    #     include ActionController::OpenApi::TestHelper
    #
    #     test "GET /items/:id" do
    #       get "/items/1"
    #       assert_response_conforms_to_openapi_schema
    #     end
    #   end
    module TestHelper
      # Fails unless the last `response` matches the schema of the action that rendered it.
      #
      # Unlike {ControllerMethods#validate_response_by_openapi_schema!}, it doesn't look at the
      # request's `Accept` header, and so fails for every media type that isn't declared. It also
      # fails if the action has no schema file.
      #
      # @return [void]
      def assert_response_conforms_to_openapi_schema
        TestHelper::Assertion.new(response).call
      end
    end
  end
end
