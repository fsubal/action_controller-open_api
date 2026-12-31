module ActionController
  module OpenApi
    # The superclass of all exceptions of the gem.
    #
    # Rails responds to a {RequestValidationError} with a 400, and to the others with a 500,
    # unless you rescue them.
    #
    # @example Tell the client what was wrong
    #   class ApplicationController < ActionController::Base
    #     rescue_from ActionController::OpenApi::RequestValidationError do |e|
    #       render json: { errors: e.validation_errors }, status: :bad_request
    #     end
    #   end
    class Error < StandardError; end

    # What {RequestValidationError} and {ResponseValidationError} have in common.
    #
    # Keeps the rejected values apart from what is likely to be rendered.
    module ValidationErrors
      # What was wrong, without the rejected values or the schema.
      #
      # `"pointer"` is a JSON Pointer to the rejected value, such as `/items/0/name`, or `""` for
      # the whole body. Of a missing property, it is where that would be. For a parameter, it
      # starts from the parameter's value.
      #
      # `"type"` is the JSON Schema keyword that wasn't met, such as `required`, `type` or `enum`,
      # or else `schema` for a value that a `false` schema never allows, `media_type`,
      # `invalid_json` or `undeclared_status`.
      #
      # @example
      #   { "error" => "value at `/age` is not an integer", "pointer" => "/age", "type" => "type" }
      #
      # @return [Array<Hash{String => String}>] each with the message as `"error"`, `"pointer"`
      #   and `"type"`. One about a parameter also has its name as `"parameter"`, and `"in"`
      attr_reader :validation_errors

      # json_schemer's own errors. They hold the rejected values, passwords
      # included, and the whole schema, so never send them to a client.
      #
      # @return [Array<Hash>]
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

    # The request's parameters or body don't match the schema.
    class RequestValidationError < Error
      include ValidationErrors

      # @api private
      def initialize(errors)
        assign_validation_errors(errors)
        super("Request validation failed: #{validation_error_messages}")
      end
    end

    # {ControllerMethods#openapi_body_params} or {ControllerMethods#openapi_query_params} was
    # called in an action without a schema file.
    class MissingSchemaError < Error
      # @api private
      def initialize(controller_path, action_name)
        super("No OpenAPI schema found for #{controller_path}##{action_name}. " \
              "openapi_body_params and openapi_query_params require a schema file at " \
              "#{SchemaFile.expected_path(controller_path, action_name)}")
      end
    end

    # A schema file can't be parsed, or refers to a partial in a way that isn't possible.
    # The message names the file.
    class InvalidSchemaFileError < Error
      # @api private
      attr_reader :path, :reason

      # @api private
      def initialize(path, reason)
        @path = path
        @reason = reason
        super("Could not read the schema file #{path}: #{reason}")
      end
    end

    # A document that {Configuration#document} can't define, or that nothing defines.
    class DocumentError < Error; end

    # The response doesn't match the schema, or has a status or a media type that the schema
    # doesn't declare.
    class ResponseValidationError < Error
      include ValidationErrors

      # @api private
      def initialize(errors)
        assign_validation_errors(errors)
        super("Response validation failed: #{validation_error_messages}")
      end
    end
  end
end
