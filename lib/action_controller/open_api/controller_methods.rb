module ActionController
  module OpenApi
    module ControllerMethods
      extend ActiveSupport::Concern

      included do
        class_attribute :_openapi_schema_resolver, instance_writer: false, default: SchemaResolver.new
      end

      private

      # For `around_action`: both of the below.
      def validate_by_openapi_schema!
        validate_request_by_openapi_schema!
        yield
        validate_response_by_openapi_schema!
      end

      # For `before_action`.
      def validate_request_by_openapi_schema!
        RequestValidator.new(openapi_schema).validate!(request) if openapi_schema
      end

      # For `after_action`.
      def validate_response_by_openapi_schema!
        return unless openapi_schema

        ResponseValidator.new(openapi_schema).validate!(response, requested_formats: request.formats)
      rescue ResponseValidationError
        discard_rendered_response
        raise
      end

      # The action has already rendered, so a `rescue_from` handler could not
      # render without this. The status becomes 500 so that a handler that
      # renders nothing does not turn the failure into an empty success.
      def discard_rendered_response
        return if response.committed?

        response.reset_body!
        # `self.response_body = nil` resets only the response, not this, which
        # is what `render` checks.
        @_response_body = nil
        response.status = 500
        # `render` keeps a Content-Type that is already set.
        response.headers.delete("Content-Type")
        response.headers.delete("Location")
      end

      def openapi_schema
        @openapi_schema ||= self.class._openapi_schema_resolver.resolve(
          controller_path,
          action_name,
          view_paths
        )
      end

      # What the schema's `requestBody` declares, for `item.update!(openapi_body_params)`.
      # Read from the body alone: `params` also has the path and the query, and
      # the path's `id` would replace the body's there.
      def openapi_body_params
        permit_list = openapi_action_parameter.body_permit_list
        ActionController::Parameters.new(request.request_parameters).permit(*permit_list)
      end

      # What the schema's `parameters` declare with `in: query`.
      def openapi_query_params
        permit_list = openapi_action_parameter.query_permit_list
        ActionController::Parameters.new(request.query_parameters).permit(*permit_list)
      end

      def openapi_action_parameter
        schema = openapi_schema
        raise MissingSchemaError.new(controller_path, action_name) unless schema

        ActionParameter.new(schema, defs: schema["$defs"] || {}, media_type: request.media_type)
      end
    end
  end
end
