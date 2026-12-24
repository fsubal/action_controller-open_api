module ActionController
  module OpenApi
    # Derives Rails strong-parameters permit lists from an OpenAPI schema, as
    # arrays suitable for ActionController::Parameters#permit.
    # Used by ControllerMethods#openapi_body_params and #openapi_query_params.
    class ActionParameter
      # `media_type` is the request's, which decides between several body schemas.
      def initialize(schema, defs: {}, media_type: nil)
        @schema = schema
        @media_type = media_type
        @applicable = ApplicableSchemas.new(defs)
      end

      def body_permit_list
        return [] unless @schema["requestBody"]

        content = @schema.dig("requestBody", "content") || {}
        declared = MediaType.declared(content, @media_type)
        body_schema = (declared && MediaType.schema_of(content, declared)) ||
                      MediaType.json_schema(content) ||
                      MediaType.form_schema(content)

        properties_to_permit_list(@applicable.of(body_schema))
      end

      def query_permit_list
        Array(@schema["parameters"])
          .select { |p| p["in"] == "query" }
          .flat_map { |p| schema_to_permit([p["name"]], @applicable.of(p["schema"])) }
      end

      private

      # Converts the `properties` of schemas that all apply to one object.
      #
      # Scalars           → :key
      # Arrays            → { key: [] }          (array of scalars)
      #                     { key: [nested...] }  (array of objects)
      # Objects           → { key: [nested...] }
      # Free-form objects → { key: {} }
      #
      # An array or object that may also be null or a scalar is listed as :key too,
      # without which `permit` drops the null.
      #
      # `path` has the names that lead here, and `outer` the schemas with
      # properties of each object around this one. The same again would go on forever.
      def properties_to_permit_list(schemas, path = [], outer = [])
        names = schemas.flat_map { |schema| (schema["properties"] || {}).keys }.uniq
        level = schemas.select { |schema| schema["properties"] }.map(&:object_id).uniq.sort
        raise RecursiveSchemaError, path if outer.include?(level)

        names.flat_map do |name|
          properties = schemas.flat_map { |schema| @applicable.of(schema.dig("properties", name)) }
          schema_to_permit([*path, name], properties, [*outer, level])
        end
      end

      def schema_to_permit(path, schemas, outer = [])
        key = path.last.to_sym
        types = schemas.flat_map { |schema| Array(schema["type"]) }

        if types.include?("object") || schemas.any? { |schema| schema["properties"] }
          filter = object_filter(schemas, path, outer)
        elsif types.include?("array")
          filter = properties_to_permit_list(schemas.flat_map { |schema| @applicable.of(schema["items"]) }, path, outer)
        else
          return [key]
        end

        (types - %w[object array]).any? ? [key, { key => filter }] : [{ key => filter }]
      end

      def object_filter(schemas, path, outer)
        additional = schemas.map { |schema| schema["additionalProperties"] }.compact
        return {} if additional.any?

        properties = properties_to_permit_list(schemas, path, outer)
        properties.empty? && additional.empty? ? {} : properties
      end
    end
  end
end
