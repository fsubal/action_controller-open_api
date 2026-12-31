module ActionController
  module OpenApi
    # What every controller has, without an `include`: callbacks that validate against the
    # action's schema file, and strong parameters that are read from it.
    #
    # The methods are private, as they are for use inside of the controller.
    #
    # @example
    #   class ItemsController < ApplicationController
    #     around_action :validate_by_openapi_schema!
    #
    #     def index
    #       render json: Item.where(openapi_query_params)
    #     end
    #
    #     def create
    #       item = Item.create!(openapi_body_params)
    #       render json: item, status: :created
    #     end
    #   end
    module ControllerMethods
      extend ActiveSupport::Concern

      included do
        class_attribute :_openapi_schema_resolver, instance_writer: false, default: SchemaResolver.new
      end

      private

      # Validates the request, runs the action, and validates the response. For `around_action`.
      #
      # An action without a schema file is not validated, so `ApplicationController` can have this.
      #
      # @example
      #   around_action :validate_by_openapi_schema!
      #
      # @return [void]
      # @raise [RequestValidationError] before the action runs
      # @raise [ResponseValidationError] after it has run. See {#validate_response_by_openapi_schema!}
      # @raise [InvalidSchemaFileError] if the schema file can't be read
      # @!visibility public
      def validate_by_openapi_schema!
        validate_request_by_openapi_schema!
        yield
        validate_response_by_openapi_schema!
      end

      # Validates the parameters and the body of the request. For `before_action`.
      #
      # @example
      #   before_action :validate_request_by_openapi_schema!
      #
      # @return [void]
      # @raise [RequestValidationError] if the request doesn't match the schema
      # @raise [InvalidSchemaFileError] if the schema file can't be read
      # @!visibility public
      def validate_request_by_openapi_schema!
        RequestValidator.new(openapi_schema).validate!(request) if openapi_schema
      end

      # Validates the status, the media type and the body of the response. For `after_action`.
      #
      # The action has already run, and may have saved a record. If the response doesn't match,
      # it is discarded and the status becomes 500, so that a `rescue_from` can render another.
      #
      # @example Validate responses only outside of production
      #   before_action :validate_request_by_openapi_schema!
      #   after_action :validate_response_by_openapi_schema!, unless: -> { Rails.env.production? }
      #
      # @return [void]
      # @raise [ResponseValidationError] if the response doesn't match the schema, or the schema
      #   doesn't declare its status or media type
      # @raise [InvalidSchemaFileError] if the schema file can't be read
      # @!visibility public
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

      # The properties that the schema's `requestBody` declares, as permitted parameters.
      # Others are dropped, as `permit` does.
      #
      # Read from the body alone: `params` also has the path and the query, and
      # the path's `id` would replace the body's there. The copy that `wrap_parameters`
      # adds to `params` is not included either.
      #
      # If the schema declares an array, this returns an array.
      #
      # This doesn't validate. Use it along with {#validate_request_by_openapi_schema!}.
      #
      # @example
      #   item.update!(openapi_body_params)
      #
      # @example A body that is an array
      #   openapi_body_params.each { |attributes| Item.create!(attributes) }
      #
      # @return [ActionController::Parameters, Array] permitted
      # @raise [MissingSchemaError] if the action has no schema file
      # @raise [InvalidSchemaFileError] if the schema file can't be read
      # @!visibility public
      def openapi_body_params
        openapi_action_parameter.permit_body(RequestBody.values(request))
      rescue JSON::ParserError => e
        # As Rails does for the JSON that it parses itself, which gives a 400.
        raise ActionDispatch::Http::Parameters::ParseError, e.message
      end

      # The query parameters that the schema's `parameters` declare with `in: query`, as
      # permitted parameters. Those in the path are not included: read them from `params`.
      #
      # This doesn't validate. Use it along with {#validate_request_by_openapi_schema!}.
      #
      # @example
      #   Item.where(openapi_query_params)
      #
      # @return [ActionController::Parameters] permitted
      # @raise [MissingSchemaError] if the action has no schema file
      # @raise [InvalidSchemaFileError] if the schema file can't be read
      # @!visibility public
      def openapi_query_params
        openapi_action_parameter.permit_query(request.query_parameters)
      end

      def openapi_action_parameter
        schema = openapi_schema
        raise MissingSchemaError.new(controller_path, action_name) unless schema

        ActionParameter.new(schema, defs: schema["$defs"] || {}, media_type: request.media_type)
      end
    end
  end
end
