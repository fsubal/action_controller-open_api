module ActionController
  module OpenApi
    # Finds what a schema refers to in `$defs`, the only place a `$ref` may lead.
    module Definitions
      REF = %r{\A#/\$defs/([^/]+)}

      module_function

      # "#/$defs/User" => "User", nil for any other
      def name_in(ref)
        return unless ref.is_a?(String)

        ref[REF, 1]&.gsub("~1", "/")&.gsub("~0", "~")
      end

      # The definitions that `schema` needs, also through each other, by name.
      def needed_by(schema, defs, found = {})
        names_in(schema).each do |name|
          next if found.key?(name) || !defs.key?(name)

          found[name] = defs[name]
          needed_by(defs[name], defs, found)
        end
        found
      end

      # `schema` with the definitions it needs, so that it can be used by itself.
      def bundle(schema, defs)
        return schema unless schema.is_a?(Hash)

        needed = needed_by(schema, defs.merge(schema["$defs"] || {}))
        needed.empty? ? schema : schema.merge("$defs" => needed)
      end

      def names_in(value)
        case value
        when Hash
          own = [value["$ref"], *mapping_of(value).values].map { |ref| name_in(ref) }
          own.compact + value.values.flat_map { |child| names_in(child) }
        when Array then value.flat_map { |child| names_in(child) }
        else []
        end
      end

      # A discriminator names schemas by reference too.
      def mapping_of(value)
        value["mapping"].is_a?(Hash) ? value["mapping"] : {}
      end
      private_class_method :names_in, :mapping_of
    end
  end
end
