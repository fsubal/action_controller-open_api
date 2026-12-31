module ActionController
  module OpenApi
    # Keeps what an OpenAPI schema declares of a request's values, as permitted
    # ActionController::Parameters. It follows the schema and the values together,
    # as a list for `permit` can't express arrays of arrays, arrays of free-form
    # objects or schemas that refer to themselves.
    # Used by ControllerMethods#openapi_body_params and #openapi_query_params.
    #
    # @api private
    class ActionParameter
      # What Rails calls the parts of a date in a form, such as `written_on(1i)`.
      MULTIPARAMETER = /\A(.+)\(\d+[if]?\)\z/m

      # `media_type` is the request's, which decides between several body schemas.
      def initialize(schema, defs: {}, media_type: nil)
        @schema = schema
        @media_type = media_type
        @applicable = ApplicableSchemas.new(defs)
      end

      # An array where the schema declares one, as a body can be one by itself.
      def permit_body(values)
        schemas = @applicable.of(body_schema)
        return permit_array(values, schemas) if array?(schemas) && (values.is_a?(Array) || !object?(schemas))

        permit(values.is_a?(Hash) ? values : {}, schemas)
      end

      def permit_query(values)
        declared = Array(@schema["parameters"]).select { |p| p["in"] == "query" }
        permit(values, [{ "properties" => declared.to_h { |p| [p["name"], p["schema"]] } }])
      end

      private

      def body_schema
        content = @schema.dig("requestBody", "content") || {}
        declared = MediaType.declared(content, @media_type)
        (declared && MediaType.schema_of(content, declared)) ||
          MediaType.json_schema(content) ||
          MediaType.form_schema(content)
      end

      def permit(values, schemas)
        unpermitted = []
        permitted = declared_properties(values, schemas, unpermitted)
        report(unpermitted.uniq - ActionController::Parameters.always_permitted_parameters)
        ActionController::Parameters.new(permitted).permit!
      end

      def permit_array(values, schemas)
        unpermitted = []
        permitted = values.is_a?(Array) ? filter(values, schemas, unpermitted).first : []
        report(unpermitted.uniq)
        # Parameters turn the hashes into parameters, at every level.
        ActionController::Parameters.new("array" => permitted).permit!["array"]
      end

      def types_of(schemas)
        schemas.flat_map { |schema| Array(schema["type"]) }
      end

      def array?(schemas)
        types_of(schemas).include?("array")
      end

      def object?(schemas)
        types_of(schemas).include?("object") || schemas.any? { |schema| schema["properties"] }
      end

      # Each of these returns the part of the value to keep, in an array that is
      # empty if there is none, since nil may be a value to keep.
      # `schemas` all apply to the value.
      def filter(value, schemas, unpermitted)
        types = types_of(schemas)
        object = object?(schemas)

        case value
        when Hash
          return [] unless object

          [free_form?(schemas) ? anything(value).first : declared_properties(value, schemas, unpermitted)]
        when Array
          return [] unless types.include?("array")

          items = applicable(schemas) { |schema| schema["items"] }
          [value.flat_map { |item| filter(item, items, unpermitted) }]
        else
          structured = object || types.include?("array")
          scalar?(value) && (!structured || (types - %w[object array]).any?) ? [value] : []
        end
      end

      def declared_properties(values, schemas, unpermitted)
        names = property_names(schemas)
        permitted = values.each_with_object({}) do |(key, value), result|
          key = key.to_s
          name = names.include?(key) ? key : multiparameter_name(key, value)
          next unless names.include?(name)

          properties = applicable(schemas) { |schema| schema.dig("properties", name) }
          filter(value, properties, unpermitted).each { |kept| result[key] = kept }
        end
        unpermitted.concat(values.keys.map(&:to_s) - permitted.keys)
        permitted
      end

      def multiparameter_name(key, value)
        key[MULTIPARAMETER, 1] if scalar?(value)
      end

      def property_names(schemas)
        schemas.flat_map { |schema| (schema["properties"] || {}).keys }.uniq
      end

      # Without duplicates, which could double at each level of a schema that
      # refers to itself. The client chooses how many levels there are.
      def applicable(schemas, &part)
        schemas.flat_map { |schema| @applicable.of(part.call(schema)) }.uniq(&:object_id)
      end

      def free_form?(schemas)
        additional = schemas.map { |schema| schema["additionalProperties"] }.compact
        additional.any? || (additional.empty? && property_names(schemas).empty?)
      end

      def anything(value)
        case value
        when Hash
          [value.each_with_object({}) { |(key, child), result| anything(child).each { |kept| result[key.to_s] = kept } }]
        when Array then [value.flat_map { |item| anything(item) }]
        else scalar?(value) ? [value] : []
        end
      end

      def scalar?(value)
        ActionController::Parameters::PERMITTED_SCALAR_TYPES.any? { |type| value.is_a?(type) }
      end

      # As `permit` does, by `config.action_controller.action_on_unpermitted_parameters`.
      def report(keys)
        return if keys.empty?

        case ActionController::Parameters.action_on_unpermitted_parameters
        when :log
          ActiveSupport::Notifications.instrument("unpermitted_parameters.action_controller", keys: keys, context: {})
        when :raise
          raise ActionController::UnpermittedParameters, keys
        end
      end
    end
  end
end
