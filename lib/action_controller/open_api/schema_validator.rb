module ActionController
  module OpenApi
    # Validates a value against a JSON Schema, and describes each mismatch as an entry of
    # `validation_errors`: a message, where in the value it is, and which keyword refused it.
    #
    # @api private
    class SchemaValidator
      # json_schemer has the expected type here where the schema names only one.
      JSON_TYPES = %w[array boolean integer null number object string].freeze

      # A value that isn't allowed at all fails a schema that is `false`, under one of these.
      FALSE_SCHEMAS = %w[additionalProperties unevaluatedProperties unevaluatedItems items].freeze

      # What follows these in a pointer is a name or an index, not a keyword.
      CONTAINERS = %w[properties patternProperties dependentSchemas $defs definitions allOf anyOf oneOf prefixItems].freeze

      # A schema's own `$defs` add to the operation's and shadow them.
      def initialize(schema, defs)
        @schema = defs.empty? ? schema : schema.merge("$defs" => defs.merge(schema["$defs"] || {}))
      end

      # `"details"` are for `unsafe_details` alone.
      def errors(value)
        # OpenAPI 3.1 schemas are JSON Schema 2020-12. Named here, so that an
        # application's own `JSONSchemer.configure` doesn't change the dialect. A `pattern`
        # is a JavaScript one, where `^` and `$` are the ends of the string, not of a line.
        schemer = JSONSchemer.schema(@schema, meta_schema: JSONSchemer.draft202012, regexp_resolver: "ecma")
        schemer.validate(value).flat_map { |error| entries(error) }
      end

      private

      def entries(error)
        missing = error.dig("details", "missing_keys")
        return missing_entries(error, missing) if error["type"] == "required" && missing&.any?

        [{ "error" => message(error), "pointer" => error["data_pointer"], "type" => keyword(error), "details" => error }]
      end

      # One for each property, so that a form can show it at the field.
      def missing_entries(error, missing)
        entries = missing.map do |name|
          {
            "error" => message(error).sub(/#{Regexp.escape(missing.join(", "))}\z/) { name },
            "pointer" => "#{error["data_pointer"]}/#{name.gsub("~", "~0").gsub("/", "~1")}",
            "type" => "required"
          }
        end
        entries.first["details"] = error
        entries
      end

      def message(error)
        error["error"] || error["type"]
      end

      def keyword(error)
        return "type" if JSON_TYPES.include?(error["type"])
        return error["type"] unless error["type"] == "schema"

        last = last_keyword(error["schema_pointer"])
        FALSE_SCHEMAS.include?(last) ? last : "schema"
      end

      # The keyword that a pointer into a schema ends with, nil if it ends with a name, as
      # `/properties/items` does. Read from the start, as `properties` may be a name too.
      def last_keyword(pointer)
        segments = pointer.split("/").drop(1)
        while (keyword = segments.shift)
          return keyword if segments.empty?

          segments.shift if CONTAINERS.include?(keyword)
        end
      end
    end
  end
end
