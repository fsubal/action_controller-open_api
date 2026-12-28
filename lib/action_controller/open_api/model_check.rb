module ActionController
  module OpenApi
    # Compares schemas that name a model (`x-model: User`) with the columns of its table,
    # to find e.g. a `type: string` for a column that can be null.
    #
    # It reports only what the columns prove. A property without a column, or whose reader
    # the model overrides, is counted as unchecked.
    class ModelCheck
      Issue = Struct.new(:severity, :file, :message) do
        def to_s
          "#{severity}: #{file}: #{message}"
        end
      end

      # A schema with what its references mean, and the file it is written in.
      Node = Struct.new(:schema, :defs, :files, :file) do
        def [](key)
          schema[key]
        end

        def with(schema)
          self.class.new(schema, defs, files, file)
        end

        def referenced
          target = Definitions.referred_by(schema["$ref"], defs)
          self.class.new(target, defs, files, files[Definitions.name_in(schema["$ref"])] || file) if target
        end

        # What says something about the same value.
        def parts
          [referenced, *%w[allOf anyOf oneOf].flat_map { |key| Array(schema[key]).map { |part| with(part) } }]
            .compact.select { |part| part.schema.is_a?(Hash) }
        end
      end

      # A value of each JSON type that Rails may render for a column of the type. Those not
      # listed, such as `json`, may hold anything. A decimal is rendered as a string, though
      # views often make it a number.
      SAMPLES = {
        string: ["a"], text: ["a"], uuid: ["a"], citext: ["a"], inet: ["a"], enum: ["a"],
        integer: [1], bigint: [1], float: [1.5], decimal: ["1.5", 1.5, 1], boolean: [true],
        date: ["a"], datetime: ["a"], timestamp: ["a"], timestamptz: ["a"], time: ["a"]
      }.freeze

      # Schemas in these say what a value isn't, or only choose between others.
      NEGATIVE = %w[not if $defs].freeze

      def initialize(root:, view_paths:)
        @root = Pathname(root.to_s)
        @issues = {}
        @properties = {}
        @models = {}
        SchemaFinder.new(view_paths).find_all.each { |entry| check_file(entry) }
      end

      def errors
        issues.select { |issue| issue.severity == :error }
      end

      def warnings
        issues.select { |issue| issue.severity == :warning }
      end

      def checked_count
        @properties.count { |_, checked| checked }
      end

      def unchecked_count
        @properties.count { |_, checked| !checked }
      end

      # Whether any schema names a model.
      def any?
        @models.any?
      end

      private

      def issues
        @issues.keys
      end

      def report(severity, file, message)
        @issues[Issue.new(severity, file, message)] = true
      end

      def check_file(entry)
        partials = PartialSchemas.new(entry[:path], entry[:controller_path])
        operation = partials.load
        return unless operation.is_a?(Hash)

        files = partials.definition_files.transform_values { |path| relative(path) }
        root = Node.new(operation, operation["$defs"] || {}, files, relative(entry[:path]))
        request_body = operation["requestBody"]
        walk_contents(root, [request_body], :request)
        walk_contents(root, operation["responses"].is_a?(Hash) ? operation["responses"].values : [], :response)
      end

      def relative(path)
        file = Pathname(path.to_s).relative_path_from(@root).to_s
        file.start_with?("../") ? path.to_s : file
      end

      def walk_contents(root, holders, direction)
        seen = {}.compare_by_identity
        holders.each do |holder|
          content = holder["content"] if holder.is_a?(Hash)
          next unless content.is_a?(Hash)

          content.each_value { |media| walk(root.with(media["schema"]), direction, seen) if media.is_a?(Hash) }
        end
      end

      def walk(node, direction, seen)
        schema = node.schema
        return schema.each { |child| walk(node.with(child), direction, seen) } if schema.is_a?(Array)
        return if !schema.is_a?(Hash) || seen.key?(schema)

        seen[schema] = true
        node = Node.new(schema, node.defs.merge(schema["$defs"]), node.files, node.file) if schema["$defs"].is_a?(Hash)
        check_model(node, direction) if schema.key?(ModelAnnotations::MODEL)
        walk(node.referenced, direction, seen) if node.referenced

        schema.each do |key, child|
          next if NEGATIVE.include?(key)

          case Definitions.kind_of(key, child)
          when :literal, :ref, :discriminator then next
          when :named then child.each_value { |member| walk(node.with(member), direction, seen) }
          else walk(node.with(child), direction, seen)
          end
        end
      end

      def check_model(node, direction)
        name = node[ModelAnnotations::MODEL]
        @models[name] = find_model(name) unless @models.key?(name)
        model = @models[name]
        return report(:error, node.file, "x-model #{name.inspect} is not a model with a table") unless model

        check = direction == :request ? :check_request : :check_response
        properties_of(node).each do |property, declared|
          column = column_of(model, property, declared)
          if column
            accepts = ->(value, exact) { property_accepts?(node, property, value, exact) }
            send(check, model, column, accepts, declared) do |severity, message|
              report(severity, declared.file, "#{property}: #{message}")
            end
          end
          @properties[[declared.file, name, property]] = !column.nil?
        end
      end

      # Loaded by name. An error in the model's own file is raised.
      def find_model(name)
        model = name.safe_constantize if name.is_a?(String)
        model if model.respond_to?(:columns_hash) && !model.abstract_class? && model.table_exists?
      end

      # The properties of a schema and of its parts, each with the first schema that has it.
      # A part with a model of its own is checked against that.
      def properties_of(node, seen = {}.compare_by_identity)
        return {} if seen.key?(node.schema)

        seen[node.schema] = true
        own = node["properties"].is_a?(Hash) ? node["properties"].transform_values { |property| node.with(property) } : {}
        node.parts.reject { |part| part.schema.key?(ModelAnnotations::MODEL) }.reduce(own) do |properties, part|
          properties_of(part, seen).merge(properties)
        end
      end

      # nil if there is none to compare the property with.
      def column_of(model, property, declared)
        annotation = declared.schema.is_a?(Hash) ? declared.schema.fetch(ModelAnnotations::COLUMN, property) : property
        return if annotation == false

        attribute = model.attribute_aliases.fetch(annotation.to_s, annotation.to_s)
        column = model.columns_hash[attribute]
        unless column
          if annotation != property
            report(:error, declared.file, "#{property}: x-column #{annotation.inspect} is not a column of #{model.table_name}. " \
                                          "Write a column's name, or false to leave the property unchecked")
          end
          return
        end
        column unless overridden?(model, annotation.to_s) || overridden?(model, attribute)
      end

      def check_response(model, column, accepts, _declared)
        name = "#{model.table_name}.#{column.name}"
        if nullable?(model, column) && !accepts.call(nil, true)
          yield :error, "#{name} can be null, but the schema doesn't allow null. Allow it, or make the column NOT NULL"
        end

        enum = model.defined_enums[column.name]
        samples = enum ? ["a"] : samples_for(model, column)
        if samples&.none? { |sample| accepts.call(sample, false) }
          yield :error, "#{name} is #{enum ? "an enum" : "of type #{column.type}"}, which the schema's type doesn't fit"
        elsif enum
          missing = enum.keys.reject { |key| accepts.call(key, true) }
          yield :warning, "the schema doesn't allow #{missing.join(", ")}, of the enum #{name}" if missing.any?
        end
      end

      def check_request(model, column, accepts, declared)
        name = "#{model.table_name}.#{column.name}"
        if !column.null && !primary_key?(model, column) && accepts.call(nil, true)
          yield :warning, "the schema allows null, but #{name} is NOT NULL"
        end

        enum = model.defined_enums[column.name]
        return unless enum

        # Rails takes an enum's value as well as its key.
        unknown = values_of(declared).select { |value| accepts.call(value, true) } - [nil, *enum.keys, *enum.values]
        yield :warning, "the schema allows #{unknown.join(", ")}, which the enum #{name} doesn't have" if unknown.any?
      end

      def nullable?(model, column)
        column.null && !primary_key?(model, column)
      end

      def primary_key?(model, column)
        Array(model.primary_key).include?(column.name)
      end

      # nil where the value may be anything.
      def samples_for(model, column)
        return [[]] if column.respond_to?(:array) && column.array

        type = model.type_for_attribute(column.name)
        # Its `type` is the column's, not that of what it holds.
        return if type.respond_to?(:coder)

        SAMPLES[type.type]
      end

      # Rails defines the readers in modules of its own.
      def overridden?(model, reader)
        model.define_attribute_methods
        return false unless model.method_defined?(reader)

        owner = model.instance_method(reader).owner
        !owner.is_a?(ActiveRecord::AttributeMethods::GeneratedAttributeMethods) && !owner.name.to_s.start_with?("ActiveRecord::")
      end

      # Whether the object's schema allows `value` for the property.
      def property_accepts?(node, property, value, exact)
        allowed?(node) do |part|
          properties = part["properties"]
          !properties.is_a?(Hash) || !properties.key?(property) || accepts?(part.with(properties[property]), value, exact)
        end
      end

      # By type, `enum` and `const`. Unless `exact`, `value` stands for all of its type.
      def accepts?(node, value, exact)
        return node.schema != false unless node.schema.is_a?(Hash)

        allowed?(node) do |part|
          values = part.schema.key?("const") ? [part["const"]] : part["enum"]
          (!part.schema.key?("type") || Array(part["type"]).intersect?(json_types(value))) &&
            (!values.is_a?(Array) || values.any? { |other| exact ? other == value : json_types(other).intersect?(json_types(value)) })
        end
      end

      # Whether the block holds for a schema along with its parts, as `allOf` and the like
      # combine them.
      def allowed?(node, seen = [], &)
        return node.schema != false unless node.schema.is_a?(Hash)
        return true if seen.any? { |schema| schema.equal?(node.schema) }

        seen += [node.schema]
        all = [node.referenced, *Array(node["allOf"]).map { |part| node.with(part) }].compact
        yield(node) &&
          all.all? { |part| allowed?(part, seen, &) } &&
          %w[anyOf oneOf].all? { |key| !node[key].is_a?(Array) || node[key].any? { |part| allowed?(node.with(part), seen, &) } }
      end

      def json_types(value)
        case value
        when nil then ["null"]
        when true, false then ["boolean"]
        when Integer then %w[integer number]
        when Numeric then ["number"]
        when String then ["string"]
        when Array then ["array"]
        else ["object"]
        end
      end

      def values_of(node, seen = {}.compare_by_identity)
        return [] if !node.schema.is_a?(Hash) || seen.key?(node.schema)

        seen[node.schema] = true
        own = node.schema.key?("const") ? [node["const"]] : Array(node["enum"])
        own | node.parts.flat_map { |part| values_of(part, seen) }
      end
    end
  end
end
