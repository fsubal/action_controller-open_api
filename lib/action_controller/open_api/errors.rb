module ActionController
  module OpenApi
    class Error < StandardError; end

    class RequestValidationError < Error
      attr_reader :validation_errors

      def initialize(validation_errors)
        @validation_errors = validation_errors
        super("Request validation failed: #{validation_errors.map { |e| e["error"] || e[:error] }.join(", ")}")
      end
    end

    class MissingSchemaError < Error
      def initialize(controller_path, action_name)
        super("No OpenAPI schema found for #{controller_path}##{action_name}. " \
              "openapi_body_params and openapi_query_params require a schema file at " \
              "#{SchemaFile.expected_path(controller_path, action_name)}")
      end
    end

    class InvalidSchemaFileError < Error
      def initialize(path, reason)
        super("Could not read the schema file #{path}: #{reason}")
      end
    end

    class ResponseValidationError < Error
      attr_reader :validation_errors

      def initialize(validation_errors)
        @validation_errors = validation_errors
        super("Response validation failed: #{validation_errors.map { |e| e["error"] || e[:error] }.join(", ")}")
      end
    end
  end
end
