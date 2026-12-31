require "action_controller/open_api"

module ActionController
  module OpenApi
    module TestHelper
      # What the Minitest assertion and the RSpec matcher have in common.
      #
      # @api private
      class Assertion
        attr_reader :request, :response

        def initialize(response)
          @response = response
          @request = response.request
        end

        def call
          message = failure_message
          fail!(message) if message
        end

        # Returns nil if the response conforms to the schema
        def failure_message
          unless controller_path && action_name
            return "Could not determine controller/action from the request. " \
                   "Make sure the request has been dispatched through Rails routing."
          end

          unless schema
            return "No OpenAPI schema found for #{controller_path}##{action_name}. " \
                   "Expected file at #{SchemaFile.expected_path(controller_path, action_name)}"
          end

          ResponseValidator.new(schema).validate!(response)
          nil
        rescue ResponseValidationError => e
          message = "Response does not conform to OpenAPI schema for #{controller_path}##{action_name}:\n"

          e.validation_errors.each do |error|
            message += "  - #{error["error"] || error[:error]}\n"
          end

          message
        end

        private

        def schema
          @schema ||= SchemaResolver.new.resolve(controller_path, action_name, view_paths)
        end

        def controller_path
          @controller_path ||= request.path_parameters[:controller]
        end

        def action_name
          @action_name ||= request.path_parameters[:action]
        end

        def view_paths
          controller_class = request.controller_class

          if controller_class.respond_to?(:view_paths)
            controller_class.view_paths.map(&:to_path)
          else
            Rails.application.config.paths["app/views"].existent
          end
        rescue NameError
          Rails.application.config.paths["app/views"].existent
        end

        def fail!(message)
          raise message unless defined?(Minitest::Assertion)

          raise Minitest::Assertion, message
        end
      end
    end
  end
end
