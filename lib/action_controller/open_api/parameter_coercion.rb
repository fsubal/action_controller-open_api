module ActionController
  module OpenApi
    # Turns the strings of a URL, a header or a form into the types that their
    # schema expects. A string that isn't of the type is left for validation to refuse.
    class ParameterCoercion
      INTEGER = /\A-?\d+\z/
      NUMBER = /\A-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?\z/

      def initialize(defs)
        @applicable = ApplicableSchemas.new(defs)
      end

      def coerce(value, schema)
        coerce_with(value, @applicable.of(schema))
      end

      private

      def coerce_with(value, schemas)
        case value
        when String then coerce_string(value, schemas)
        when Array then value.map { |item| coerce_with(item, items(schemas)) }
        when Hash then value.to_h { |key, child| [key, coerce_with(child, property(schemas, key))] }
        # An uploaded file, which a schema describes as a string (`format: binary`)
        else value.respond_to?(:original_filename) ? "" : value
        end
      end

      def coerce_string(value, schemas)
        types = schemas.flat_map { |schema| Array(schema["type"]) }
        return value if types.include?("string")
        return Integer(value, 10) if types.include?("integer") && value.match?(INTEGER)
        return Float(value) if types.include?("number") && value.match?(NUMBER)
        return value == "true" if types.include?("boolean") && %w[true false].include?(value)
        return [coerce_with(value, items(schemas))] if types.include?("array")

        value
      end

      def items(schemas)
        schemas.flat_map { |schema| @applicable.of(schema["items"]) }
      end

      def property(schemas, name)
        schemas.flat_map do |schema|
          properties = schema["properties"] || {}
          @applicable.of(properties.fetch(name.to_s) { schema["additionalProperties"] })
        end
      end
    end
  end
end
