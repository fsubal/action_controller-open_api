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
          value.to_h { |key, child| [key, rewrite_member(key, child, defs, action)] }
        when Array then value.map { |child| rewrite(child, defs, action) }
        else value
        end
      end

      private

      def rewrite_member(key, child, defs, action)
        if key == "$ref"
          rewrite_ref(child, defs, action)
        elsif key == "mapping" && child.is_a?(Hash)
          child.transform_values { |ref| ref.is_a?(Hash) ? rewrite(ref, defs, action) : rewrite_ref(ref, defs, action) }
        elsif key == "schema" && child.is_a?(Hash) && child["$defs"].is_a?(Hash)
          # A schema's own `$defs` add to the operation's and shadow them.
          rewrite(child.reject { |name, _| name == "$defs" }, defs.merge(child["$defs"]), action)
        else
          rewrite(child, defs, action)
        end
      end

      def rewrite_ref(ref, defs, action)
        name = Definitions.name_in(ref)
        return rewrite(ref, defs, action) unless name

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
