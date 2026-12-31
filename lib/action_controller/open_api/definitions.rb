module ActionController
  module OpenApi
    # Finds what a schema refers to in `$defs`, the only place a `$ref` may lead.
    #
    # @api private
    module Definitions
      REF = %r{\A#/(?:\$|%24)defs/([^/]+)}

      # What these hold is data, even where it looks like a reference.
      LITERALS = %w[const enum default example examples].freeze

      # The keys in these are names, so `default` in `responses` is no literal.
      NAMED = %w[properties patternProperties dependentSchemas $defs responses content headers encoding links callbacks].freeze

      module_function

      # "#/$defs/User" => "User", nil for any other. A reference is a URI, so
      # "#/$defs/My%20User" => "My User".
      def name_in(ref)
        name = ref.is_a?(String) && ref[REF, 1]
        return unless name

        percent_decode(name).gsub("~1", "/").gsub("~0", "~")
      end

      def percent_decode(string)
        string.gsub(/(?:%\h\h)+/) { |bytes| [bytes.delete("%")].pack("H*").force_encoding(Encoding::UTF_8) }.scrub
      end

      # The definition that `ref` leads to, nil if it leads into one or elsewhere.
      def referred_by(ref, defs)
        defs[name_in(ref)] if ref.is_a?(String) && ref[REF] == ref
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

      # What the member `key` of a schema, or another part of an operation, holds.
      def kind_of(key, child)
        if LITERALS.include?(key) then :literal
        elsif key == "$ref" && child.is_a?(String) then :ref
        elsif key == "discriminator" && child.is_a?(Hash) && child["mapping"].is_a?(Hash) then :discriminator
        elsif NAMED.include?(key) && child.is_a?(Hash) then :named
        end
      end

      def names_in(value)
        case value
        when Hash then value.flat_map { |key, child| names_in_member(key, child) }
        when Array then value.flat_map { |child| names_in(child) }
        else []
        end
      end

      def names_in_member(key, child)
        case kind_of(key, child)
        when :literal then []
        when :ref then [name_in(child)].compact
        when :discriminator then child["mapping"].values.map { |target| name_in(target) || target }
        when :named then names_in(child.values)
        else names_in(child)
        end
      end
      private_class_method :names_in, :names_in_member
    end
  end
end
