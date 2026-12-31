module ActionController
  module OpenApi
    # Turns the strings of a URL, a header or a form into the types that their
    # schema expects. A string that isn't of the type is left for validation to refuse.
    #
    # @api private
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

      # The type that the schema allows, beside null, if it is only one.
      def only_type(schema)
        types = (types_of(schema, nil) || []) - ["null"]
        types.first if types.size == 1
      end

      private

      def coerce_string(value, schema)
        types = types_of(schema, value) || []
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
      # enough. nil if nothing says, which one alternative is enough for.
      def types_of(schema, value, seen = [])
        return if !schema.is_a?(Hash) || seen.any? { |other| other.equal?(schema) }

        seen += [schema]
        constraints = [schema["type"] && Array(schema["type"]), literal_types(schema, value)]
        constraints.concat(conjuncts(schema).map { |member| types_of(member, value, seen) })
        alternatives(schema).each do |members|
          types = members.map { |member| types_of(member, value, seen) }
          constraints << types.flatten.uniq if types.all?
        end
        constraints.compact.reduce { |types, others| common_types(types, others) }
      end

      # The types of `const` and `enum`. A string there allows only itself, so it
      # doesn't keep another value from being converted. Without a value, all count.
      def literal_types(schema, value)
        return unless schema.key?("const") || schema["enum"]

        literals = schema.key?("const") ? [schema["const"]] : schema["enum"]
        literals.flat_map do |literal|
          case literal
          when String then value.nil? || literal == value ? ["string"] : []
          when Integer then %w[integer number]
          when Numeric then ["number"]
          when true, false then ["boolean"]
          when Array then ["array"]
          when Hash then ["object"]
          else ["null"]
          end
        end.uniq
      end

      # Every integer is a number too.
      def common_types(types, others)
        integer = [types, others].all? { |list| list.intersect?(%w[integer number]) } && (types | others).include?("integer")
        (types & others) | (integer ? ["integer"] : [])
      end

      # What the schema says of a part of the value, such as a property, as a schema
      # that keeps the difference between `allOf` and `anyOf`. nil if it says nothing.
      def part(schema, seen = [], &pick)
        return if !schema.is_a?(Hash) || seen.any? { |other| other.equal?(schema) }

        seen += [schema]
        all = [pick.call(schema), *conjuncts(schema).map { |member| part(member, seen, &pick) }]
        alternatives(schema).each do |members|
          parts = members.map { |member| part(member, seen, &pick) }.compact
          all << { "anyOf" => parts } if parts.any?
        end
        { "allOf" => all.compact } if all.any?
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
