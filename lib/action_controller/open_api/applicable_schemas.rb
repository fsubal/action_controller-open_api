module ActionController
  module OpenApi
    # The schemas that say something about the same value: a schema, what it
    # refers to, and the members of its `allOf`, `anyOf` and `oneOf`.
    class ApplicableSchemas
      def initialize(defs)
        @defs = defs
      end

      def of(schema, seen = [])
        return [] if !schema.is_a?(Hash) || seen.any? { |other| other.equal?(schema) }

        seen += [schema]
        parts = %w[allOf anyOf oneOf].flat_map { |key| Array(schema[key]) }
        [schema, *[referenced(schema), *parts].flat_map { |part| of(part, seen) }]
      end

      # What the schema's `$ref` leads to, if anything.
      def referenced(schema)
        ref = schema["$ref"]
        @defs[ref.delete_prefix("#/$defs/")] if ref&.start_with?("#/$defs/")
      end
    end
  end
end
