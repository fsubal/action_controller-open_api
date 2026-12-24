module ActionController
  module OpenApi
    # Gathers the `$defs` of every schema file into the document's
    # `components/schemas`, and points the references there.
    #
    # Files don't share definitions, so two may have a `User` each. Where those are
    # the same, along with all they refer to, they become one component. Where they
    # differ, the later one is named after its action: `users.show.User`.
    class ComponentSchemas
      Component = Struct.new(:name, :source, :schema)

      def initialize
        @components = {}
      end

      def to_h
        @components.transform_values(&:schema)
      end

      # Adds all of `defs`, those that nothing refers to included.
      def add(defs, action)
        defs.each_key { |name| key_for(name, defs, action) }
      end

      # `value`, a part of an operation, with its references pointing to components.
      def rewrite(value, defs, action)
        case value
        when Hash
          rewritten = value.to_h { |key, child| [key, rewrite_member(key, child, defs, action)] }
          map_renamed(value, rewritten, defs)
        when Array then value.map { |child| rewrite(child, defs, action) }
        else value
        end
      end

      private

      def rewrite_member(key, child, defs, action)
        case Definitions.kind_of(key, child)
        when :literal then child
        when :ref then rewrite_ref(child, defs, action)
        when :discriminator
          child.merge("mapping" => child["mapping"].transform_values { |target| rewrite_target(target, defs, action) })
        when :named then child.transform_values { |member| rewrite(member, defs, action) }
        else
          key == "schema" ? rewrite_schema(child, defs, action) : rewrite(child, defs, action)
        end
      end

      # A discriminator's mapping may have a definition's name instead of a reference.
      def rewrite_target(target, defs, action)
        defs.key?(target) ? "#/components/schemas/#{key_for(target, defs, action)}" : rewrite_ref(target, defs, action)
      end

      # Without a mapping, a discriminator's values are the names of the schemas, so
      # one whose component has another name needs a mapping from its own.
      def map_renamed(schema, rewritten, defs)
        discriminator = rewritten["discriminator"]
        return rewritten unless discriminator.is_a?(Hash) && discriminator.key?("propertyName")

        mapping = discriminator["mapping"] || {}
        renamed = %w[oneOf anyOf].flat_map { |key| Array(schema[key]).zip(Array(rewritten[key])) }.filter_map do |before, after|
          next unless before.is_a?(Hash) && Definitions.referred_by(before["$ref"], defs)

          name = Definitions.name_in(before["$ref"])
          [name, after["$ref"]] unless after["$ref"].end_with?("/#{name}") || mapping.value?(after["$ref"])
        end
        return rewritten if renamed.empty?

        rewritten.merge("discriminator" => discriminator.merge("mapping" => renamed.to_h.merge(mapping)))
      end

      # A schema's own `$defs` add to the operation's and shadow them.
      def rewrite_schema(schema, defs, action)
        return rewrite(schema, defs, action) unless schema.is_a?(Hash) && schema["$defs"].is_a?(Hash)

        rewrite(schema.reject { |key, _| key == "$defs" }, defs.merge(schema["$defs"]), action)
      end

      def rewrite_ref(ref, defs, action)
        name = Definitions.name_in(ref)
        return ref unless name

        key = defs.key?(name) ? key_for(name, defs, action) : component_name(name)
        ref.sub(Definitions::REF, "#/components/schemas/#{key}")
      end

      def key_for(name, defs, action)
        source = { name => defs[name] }.merge(Definitions.needed_by(defs[name], defs))
        known, = @components.find { |_, component| component.name == name && component.source == source }
        return known if known

        key = free_key(component_name(name), component_name(action.tr("/", ".")))
        # Held before its schema is rewritten, since definitions may refer to each other.
        component = @components[key] = Component.new(name, source, {})
        component.schema = rewrite(defs[name], defs, action)
        key
      end

      def free_key(name, action)
        return name unless @components.key?(name)

        qualified = "#{action}.#{name}"
        return qualified unless @components.key?(qualified)

        (2..).lazy.map { |n| "#{qualified}#{n}" }.find { |key| !@components.key?(key) }
      end

      # OpenAPI allows no other characters in the name of a component.
      def component_name(name)
        name.gsub(/[^A-Za-z0-9._-]/, "_")
      end
    end
  end
end
