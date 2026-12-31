module ActionController
  module OpenApi
    # Reads an operation's schema file along with the partials it refers to, as in
    # `$ref: "./_user.schema.yaml"`. Like a view's partial, such a file has a leading
    # underscore. It holds a schema instead of an operation.
    #
    # The partials become `$defs` of the operation, named after their files
    # (`users/_user.schema.yaml` is `users_user`, and its own `Role` is
    # `users_user_Role`), so nothing else needs to know of them.
    #
    # @api private
    class PartialSchemas
      # A file, and the new names of its `$defs`.
      Source = Struct.new(:path, :names)

      # The keywords that hold a schema, schemas by name, and a list of them. What other
      # members hold, such as `x-ui`, is data, whatever its keys are.
      SCHEMA = %w[additionalProperties unevaluatedProperties items unevaluatedItems contains propertyNames not if then else contentSchema].freeze
      SCHEMAS_BY_NAME = %w[properties patternProperties dependentSchemas $defs].freeze
      SCHEMA_LISTS = %w[allOf anyOf oneOf prefixItems].freeze

      URI_SCHEME = /\A[a-z][a-z0-9+.-]*:/i

      # `controller_path` is the file's directory from its view path.
      def self.load(path, controller_path)
        new(path, controller_path).load
      end

      # The paths of the partials that the file refers to, also through each other.
      def self.paths(path, controller_path)
        new(path, controller_path).tap(&:load).paths
      end

      def initialize(path, controller_path)
        @path = Pathname(path.to_s).cleanpath
        @view_path = Pathname(@path.dirname.to_s.delete_suffix(controller_path)).cleanpath
        @defs = {}
        @names = {}
      end

      def load
        operation = SchemaFile.parse(@path)
        return operation unless operation.is_a?(Hash)

        refuse_refs(operation)
        operation_schemas(operation).each { |schema| refuse_ruby_patterns(schema, @path) }
        @taken = definition_names(operation)
        source = Source.new(@path, @taken.to_h { |name| [name, name] })
        bundled = rewrite_operation(operation, source)
        @defs.empty? ? operation : bundled.merge("$defs" => (bundled["$defs"] || {}).merge(@defs))
      end

      def paths
        @names.keys
      end

      private

      # In every `$defs`, since one inside the operation shadows the operation's.
      def definition_names(value)
        case value
        when Hash
          own = value["$defs"].is_a?(Hash) ? value["$defs"].keys : []
          own | value.values.flat_map { |child| definition_names(child) }
        when Array then value.flat_map { |child| definition_names(child) }
        else []
        end
      end

      # Nothing resolves a `$ref` outside of a schema, so validation would skip the
      # parameter, body or response without a word.
      def refuse_refs(operation)
        parts(operation).each do |part|
          next unless part["$ref"].is_a?(String)

          invalid!(Source.new(@path), part["$ref"], "only a schema can be a reference, not a whole parameter, body or response")
        end
      end

      # What is validated: the parameters, the body, the responses and their media types.
      def parts(operation)
        bodies = [operation["requestBody"], *members(operation["responses"])].grep(Hash)
        [*operation["parameters"], *bodies, *bodies.flat_map { |body| members(body["content"]) }].grep(Hash)
      end

      def operation_schemas(operation)
        parts(operation).map { |part| part["schema"] } + members(operation["$defs"])
      end

      def members(value)
        value.is_a?(Hash) ? value.values : []
      end

      # json_schemer would raise it only once a value is validated, without the file's name.
      def refuse_ruby_patterns(schema, path)
        return unless schema.is_a?(Hash)

        by_name = schema["patternProperties"]
        refuse_ruby_pattern("pattern", schema["pattern"], path)
        by_name.each_key { |pattern| refuse_ruby_pattern("patternProperties", pattern, path) } if by_name.is_a?(Hash)

        children = schema.values_at(*SCHEMA) + SCHEMAS_BY_NAME.flat_map { |key| members(schema[key]) } +
                   SCHEMA_LISTS.flat_map { |key| schema[key].is_a?(Array) ? schema[key] : [] }
        children.each { |child| refuse_ruby_patterns(child, path) }
      end

      def refuse_ruby_pattern(key, pattern, path)
        return unless pattern.is_a?(String)

        JSONSchemer.schema({ "pattern" => pattern }, regexp_resolver: "ecma").validate("").to_a
      rescue JSONSchemer::InvalidEcmaRegexp, RegexpError => e
        raise InvalidSchemaFileError.new(path, "#{key} #{pattern.inspect} is not a JavaScript regular expression, " \
                                               "where ^ and $ are the ends of the string: #{e.message}")
      end

      # A `$ref` is resolved only inside a schema, so the operation's other parts stay.
      def rewrite_operation(value, source)
        case value
        when Hash
          value.to_h do |key, child|
            kind = Definitions.kind_of(key, child)
            rewritten =
              if ["schema", "$defs"].include?(key) then rewrite_member(key, child, source)
              elsif kind == :literal then child
              elsif kind == :named then child.transform_values { |member| rewrite_operation(member, source) }
              else rewrite_operation(child, source)
              end
            [key, rewritten]
          end
        when Array then value.map { |child| rewrite_operation(child, source) }
        else value
        end
      end

      def rewrite(schema, source)
        case schema
        when Hash
          refuse_id(schema, source)
          rewritten = schema.to_h { |key, child| [key, rewrite_member(key, child, source)] }
          map_renamed(schema, rewritten, source)
        when Array then schema.map { |child| rewrite(child, source) }
        else schema
        end
      end

      # References inside a schema with an `$id` start from that schema, not from the
      # operation, where the partial's definitions go.
      def refuse_id(schema, source)
        return if source.path == @path || !schema["$id"].is_a?(String)

        raise InvalidSchemaFileError.new(source.path, "$id #{schema["$id"].inspect}: a partial can have no $id, as it is referred to by its path")
      end

      def rewrite_member(key, child, source)
        case Definitions.kind_of(key, child)
        when :literal then child
        when :ref then rewrite_ref(child, source)
        when :discriminator
          child.merge("mapping" => child["mapping"].transform_values { |target| source.names[target] || rewrite_ref(target, source) })
        when :named then child.transform_values { |member| rewrite(member, source) }
        else rewrite(child, source)
        end
      end

      # Without a mapping, a discriminator's values are the names of the definitions,
      # so those that get another name need one.
      def map_renamed(schema, rewritten, source)
        discriminator = rewritten["discriminator"]
        return rewritten unless discriminator.is_a?(Hash) && discriminator.key?("propertyName")

        mapping = discriminator["mapping"] || {}
        renamed = %w[oneOf anyOf].flat_map { |key| Array(schema[key]) }.filter_map do |member|
          name = Definitions.name_in(member["$ref"]) if member.is_a?(Hash)
          new_name = source.names[name]
          next if new_name.nil? || new_name == name || mapping.value?(new_name) || mapping.value?(reference_to(new_name))

          [name, reference_to(new_name)]
        end
        return rewritten if renamed.empty?

        rewritten.merge("discriminator" => discriminator.merge("mapping" => renamed.to_h.merge(mapping)))
      end

      def rewrite_ref(ref, source)
        return ref unless ref.is_a?(String)
        return rewrite_local_ref(ref, source) if ref.start_with?("#")

        file, fragment = ref.split("#", 2)
        # Any other is left to the validator, which knows some by their URI.
        return ref if file.match?(URI_SCHEME) || !file.match?(SchemaFile::EXTENSION_PATTERN)

        invalid!(source, ref, "a partial can be referred to only as a whole") if fragment
        reference_to(name_of(partial_path(Definitions.percent_decode(file), ref, source), ref, source))
      end

      def rewrite_local_ref(ref, source)
        return ref if source.path == @path

        name = Definitions.name_in(ref)
        invalid!(source, ref, 'a partial can refer only to "#/$defs/<name>" and to other partials') unless name
        invalid!(source, ref, "#{name.inspect} is not defined in $defs") unless source.names.key?(name)

        ref.sub(Definitions::REF) { reference_to(source.names[name]) }
      end

      def partial_path(file, ref, source)
        invalid!(source, ref, "a partial's path is relative to the file that refers to it") if file.start_with?("/")

        path = source.path.dirname.join(file).cleanpath
        invalid!(source, ref, "a partial's name has a leading underscore") unless path.basename.to_s.start_with?("_")
        invalid!(source, ref, "it is outside of #{@view_path}") if path.relative_path_from(@view_path).to_s.start_with?("../")
        invalid!(source, ref, "#{path} does not exist") unless path.file?
        path
      end

      # The definition that the partial at `path` is, which this adds the first time.
      def name_of(path, ref, source)
        return @names[path] if @names.key?(path)

        schema = SchemaFile.parse(path)
        if SchemaFile.operation?(schema)
          invalid!(source, ref, "#{path} is an operation, and a partial is a schema")
        elsif ![Hash, TrueClass, FalseClass].include?(schema.class)
          invalid!(source, ref, "#{path} is not a schema")
        end

        # Named before its content is read, since partials may refer to each other.
        name = @names[path] = reserve(definition_name(path))
        add(name, path, schema)
        name
      end

      def add(name, path, schema)
        return @defs[name] = schema unless schema.is_a?(Hash)

        refuse_ruby_patterns(schema, path)

        own = schema["$defs"].is_a?(Hash) ? schema["$defs"] : {}
        source = Source.new(path, own.keys.to_h { |key| [key, reserve("#{name}_#{key}")] })
        @defs[name] = rewrite(schema.except("$defs"), source)
        own.each { |key, definition| @defs[source.names[key]] = rewrite(definition, source) }
      end

      # "users/_user.schema.yaml" => "users_user"
      def definition_name(path)
        directory, file = path.relative_path_from(@view_path).split
        [*directory.each_filename, SchemaFile.action_name(file.to_s).delete_prefix("_")].reject { |part| part == "." }.join("_")
      end

      def reserve(name)
        free = [name].chain((2..).lazy.map { |n| "#{name}#{n}" }).find { |candidate| !@taken.include?(candidate) }
        @taken += [free]
        free
      end

      def reference_to(name)
        escaped = name.gsub("~", "~0").gsub("/", "~1")
        "#/$defs/#{ERB::Util.url_encode(escaped)}"
      end

      def invalid!(source, ref, reason)
        raise InvalidSchemaFileError.new(source.path, "$ref #{ref.inspect}: #{reason}")
      end
    end
  end
end
