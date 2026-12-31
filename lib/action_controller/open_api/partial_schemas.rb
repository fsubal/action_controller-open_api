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

      URI_SCHEME = /\A[a-z][a-z0-9+.-]*:/i

      # `controller_path` is the file's directory from its view path.
      def self.load(path, controller_path)
        new(path, controller_path).load
      end

      # The paths of the common responses and the partials that the file needs, also through each other.
      def self.paths(path, controller_path)
        paths = new(path, controller_path).tap(&:load).paths
        return paths unless paths.any? { |file| CommonResponses.file?(file) }

        # The content mapper reads the whole file, with the responses that the operation has itself.
        (paths + new(path, controller_path).tap { |common| common.with_common({ "responses" => {} }) }.paths).uniq
      end

      # Raises what an operation that refers to the partial would, for one that none refers to.
      def self.check_partial(path, controller_path)
        new(Pathname(path.to_s).dirname.join("operation"), controller_path).check(Pathname(path.to_s).cleanpath)
      end

      # The same for common responses.
      def self.check_common(path, controller_path)
        new(Pathname(path.to_s).dirname.join("operation"), controller_path).with_common({ "responses" => {} })
      end

      def initialize(path, controller_path)
        @path = Pathname(path.to_s).cleanpath
        @view_path = Pathname(@path.dirname.to_s.delete_suffix(controller_path)).cleanpath
        @defs = {}
        @taken = []
        @names = {}
      end

      def load
        operation = SchemaFile.parse(@path)
        return operation unless operation.is_a?(Hash)

        refuse_refs(operation, @path)
        Subschemas.of_operation(operation).map(&:first).each { |schema| refuse_ruby_patterns(schema, @path) }
        @taken = definition_names(operation)
        source = Source.new(@path, @taken.to_h { |name| [name, name] })
        bundled = with_common(rewrite_operation(operation, source))
        @defs.empty? ? bundled : bundled.merge("$defs" => (bundled["$defs"] || {}).merge(@defs))
      end

      def check(partial)
        name_of(partial, partial.basename.to_s, Source.new(partial))
      end

      def paths
        [*@common, *@names.keys]
      end

      # Validation passes any status of an operation without `responses`. Adding some would
      # make all others an error, so it gets none.
      def with_common(operation)
        return operation unless operation["responses"].is_a?(Hash) && (@common = CommonResponses.find(@path.dirname, @view_path))

        responses = CommonResponses.parse(@common)
        refuse_refs({ "responses" => responses }, @common)
        Subschemas.of_operation("responses" => responses).map(&:first).each do |schema|
          refuse_definitions(schema)
          refuse_ruby_patterns(schema, @common)
        end

        missing = CommonResponses.missing_from(operation["responses"], responses)
        added = missing.transform_values { |response| rewrite_operation(response, Source.new(@common, {})) }
        operation.merge("responses" => operation["responses"].merge(added))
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
      def refuse_refs(operation, path)
        Subschemas.parts(operation).map(&:first).each do |part|
          next unless part["$ref"].is_a?(String)

          invalid!(Source.new(path), part["$ref"], "only a schema can be a reference, not a whole parameter, body or response")
        end
      end

      def refuse_definitions(schema)
        return unless schema.is_a?(Hash) && schema.key?("$defs")

        raise InvalidSchemaFileError.new(@common, "a schema here can have no $defs. Make each a partial, and refer to it")
      end

      # json_schemer would raise it only once a value is validated, without the file's name.
      def refuse_ruby_patterns(root, path)
        Subschemas.each(root) do |schema, _|
          refuse_ruby_pattern("pattern", schema["pattern"], path)
          by_name = schema["patternProperties"]
          by_name.each_key { |pattern| refuse_ruby_pattern("patternProperties", pattern, path) } if by_name.is_a?(Hash)
        end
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

        invalid!(source, ref, "#{path} holds common responses, not a schema") if CommonResponses.file?(path)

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
