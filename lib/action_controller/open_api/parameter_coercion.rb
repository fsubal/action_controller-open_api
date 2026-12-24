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
        case value
        when String then coerce_string(value, schema)
        when Array then coerce_items(value, schema)
        when Hash
          value.to_h { |key, child| [key, coerce(child, part(schema) { |s| property(s, key.to_s) })] }
        # An uploaded file, which a schema describes as a string (`format: binary`)
        else value.respond_to?(:original_filename) ? "" : value
        end
      end

      private

      def coerce_string(value, schema)
        types = types_of(schema) || []
        return value if types.include?("string")
        return Integer(value, 10) if types.include?("integer") && value.match?(INTEGER)
        return Float(value) if types.include?("number") && value.match?(NUMBER)
        return value == "true" if types.include?("boolean") && %w[true false].include?(value)
        return coerce_items([value], schema) if types.include?("array")

        value
      end

      def coerce_items(values, schema)
        items = part(schema) { |s| s["items"] }
        values.map { |item| coerce(item, items) }
      end

      def property(schema, name)
        (schema["properties"] || {}).fetch(name) { schema["additionalProperties"] }
      end

      # The types that a value may have under every constraint of the schema: its
      # own `type`, `$ref` and `allOf` all hold, but one of `anyOf` or `oneOf` is
      # enough. nil if nothing says.
      def types_of(schema, seen = [])
        return if !schema.is_a?(Hash) || seen.any? { |other| other.equal?(schema) }

        seen += [schema]
        constraints = [schema["type"] && Array(schema["type"])]
        constraints.concat(conjuncts(schema).map { |member| types_of(member, seen) })
        constraints.concat(alternatives(schema).map { |members| members.map { |member| types_of(member, seen) }.compact.reduce(:|) })
        constraints.compact.reduce { |types, others| common_types(types, others) }
      end

      # Every integer is a number too.
      def common_types(types, others)
        integer = [types, others].all? { |list| (list & %w[integer number]).any? } && (types | others).include?("integer")
        (types & others) | (integer ? ["integer"] : [])
      end

      # What the schema says of a part of the value, such as a property, as a schema
      # that keeps the difference between `allOf` and `anyOf`.
      def part(schema, seen = [], &pick)
        return if !schema.is_a?(Hash) || seen.any? { |other| other.equal?(schema) }

        seen += [schema]
        all = [pick.call(schema), *conjuncts(schema).map { |member| part(member, seen, &pick) }]
        alternatives(schema).each do |members|
          parts = members.map { |member| part(member, seen, &pick) }.compact
          all << { "anyOf" => parts } if parts.any?
        end
        { "allOf" => all.compact }
      end

      def conjuncts(schema)
        [@applicable.referenced(schema), *Array(schema["allOf"])]
      end

      def alternatives(schema)
        [schema["anyOf"], schema["oneOf"]].compact
      end
    end
  end
end
