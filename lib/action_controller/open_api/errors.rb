module ActionController
  module OpenApi
    class Error < StandardError; end

    # Keeps the rejected values apart from what is likely to be rendered.
    module ValidationErrors
      # What was wrong, without the rejected values or the schema.
      attr_reader :validation_errors

      # json_schemer's own errors. They hold the rejected values, passwords
      # included, and the whole schema, so never send them to a client.
      attr_reader :unsafe_details

      private

      def assign_validation_errors(errors)
        @validation_errors = errors.map { |e| e.except("details", :details) }
        @unsafe_details = errors.filter_map { |e| e["details"] || e[:details] }
      end

      def validation_error_messages
        validation_errors.map { |e| e["error"] || e[:error] }.join(", ")
      end
    end

    class RequestValidationError < Error
      include ValidationErrors

      def initialize(errors)
        assign_validation_errors(errors)
        super("Request validation failed: #{validation_error_messages}")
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

    # A document that `config.document` can't define, or that nothing defines.
    class DocumentError < Error; end

    class ResponseValidationError < Error
      include ValidationErrors

      def initialize(errors)
        assign_validation_errors(errors)
        super("Response validation failed: #{validation_error_messages}")
      end
    end
  end
end
