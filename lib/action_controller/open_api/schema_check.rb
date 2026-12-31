module ActionController
  module OpenApi
    # Looks for mistakes that validation would pass over without a word, in the schema files,
    # against the routes, and in the files that rake tasks have generated. It changes nothing.
    #
    # @api private
    class SchemaCheck
      # `id` stays the same between versions, for other programs. `message` may not. `pointer`
      # is a JSON Pointer into the file, "" for the whole of it.
      Problem = Struct.new(:file, :severity, :id, :pointer, :message) do
        def error?
          severity == "error"
        end
      end

      WARNINGS = %w[no-route missing-schema required-not-listed undeclared-400 reserved-name].freeze

      # What a later version may read as it does `_responses`, which would break partials of that name.
      # The README promises that only these can become special without a new major version.
      RESERVED_NAMES = %w[_parameters _headers _securitySchemes].freeze

      OPERATION_KEYS = %w[
        tags summary description externalDocs operationId parameters requestBody responses callbacks deprecated security servers $defs
      ].freeze

      # JSON Schema 2020-12, and what OpenAPI 3.1 adds.
      KEYWORDS = %w[
        $id $schema $ref $anchor $dynamicRef $dynamicAnchor $vocabulary $comment $defs
        prefixItems items contains additionalProperties properties patternProperties dependentSchemas propertyNames
        if then else allOf anyOf oneOf not unevaluatedItems unevaluatedProperties
        type enum const multipleOf maximum exclusiveMaximum minimum exclusiveMinimum maxLength minLength pattern
        maxItems minItems uniqueItems maxContains minContains maxProperties minProperties required dependentRequired
        title description default deprecated readOnly writeOnly examples
        format contentEncoding contentMediaType contentSchema
        discriminator xml externalDocs example
      ].freeze

      # Keywords of other dialects, which JSON Schema 2020-12 ignores.
      REPLACEMENTS = {
        "nullable" => 'Write `type: [string, "null"]` instead',
        "definitions" => "Write `$defs` instead",
        "dependencies" => "Write `dependentRequired` or `dependentSchemas` instead"
      }.freeze

      # At the top of a file, only a schema has these.
      SCHEMA_KEYS = %w[$ref type properties required items allOf anyOf oneOf not enum const additionalProperties format pattern].freeze

      # The pages with a form of `resources`, which have no use for a schema.
      FORM_PAGES = %w[new edit].freeze

      # How many operations a difference of the document names.
      MAX_NAMES = 10

      def initialize(root:, view_paths:, configuration: OpenApi.configuration)
        @root = Pathname(root.to_s)
        @view_paths = view_paths.map { |path| Pathname(path.to_s) }
        @configuration = configuration
        @inspector = RouteInspector.new
      end

      # The application's schema files, partials included, as [path, controller path].
      # An engine's own, outside of the root, are not the application's to fix.
      def files
        @files ||= begin
          found = @view_paths.flat_map do |view_path|
            Dir.glob(view_path.join("**", SchemaFile::GLOB)).map { |file| [Pathname(file), Pathname(file).dirname.relative_path_from(view_path).to_s] }
          end
          found.uniq(&:first).reject { |path, _| relative(path).start_with?("../") }
        end
      end

      # In order of file, each file's as they were found.
      def problems
        @problems ||= begin
          @found = []
          @unresolved = []
          @mismatched = []
          files.each { |path, controller_path| check_file(path, controller_path) }
          check_missing_schemas
          check_documents
          check_routes_file
          found = @found.uniq.reject { |problem| problem.id == "invalid-file" && said?(problem) }
          found.each_with_index.sort_by { |problem, index| [problem.file, index] }.map(&:first)
        end
      end

      def failed?
        problems.any?(&:error?)
      end

      private

      # Reading a file stops at an unresolved reference too, or where it holds something else.
      def said?(problem)
        @mismatched.include?(problem.file) ||
          @unresolved.any? { |file, ref| problem.file == file && problem.message.start_with?("$ref #{ref.inspect}:") }
      end

      def report(path, id, pointer, message)
        severity = WARNINGS.include?(id) ? "warning" : "error"
        @found << Problem.new(relative(path), severity, id, pointer, message)
      end

      def relative(path)
        Pathname(path.to_s).relative_path_from(@root).to_s
      end

      def check_file(path, controller_path)
        return check_common_responses(path, controller_path) if CommonResponses.file?(path)

        content = SchemaFile.parse(path)
        partial = path.basename.to_s.start_with?("_")
        return if mismatched?(path, controller_path, content, partial)
        return report(path, "invalid-file", "", "It holds no #{partial ? "schema" : "operation"}") unless readable?(content, partial)

        return if !partial && misshapen?(path, content)

        check_reserved_name(path) if partial
        partial ? check_partial(path, content) : check_operation(path, controller_path, content)
        return PartialSchemas.check_partial(path, controller_path) if partial

        check_bad_request(path, PartialSchemas.load(path, controller_path))
      rescue InvalidSchemaFileError => e
        # Perhaps of a partial, which several files may refer to. `problems` has it once.
        report(e.path, "invalid-file", "", e.reason)
      end

      def readable?(content, partial)
        content.is_a?(Hash) || (partial && [true, false].include?(content))
      end

      # Whether a field that the document is built from has the wrong type. A field may be empty.
      def misshapen?(path, operation)
        wrong = %w[$defs requestBody responses].reject { |key| operation[key].nil? || operation[key].is_a?(Hash) }
        wrong.each { |key| report(path, "invalid-file", "/#{key}", "It is not an object") }

        parameters = operation["parameters"]
        listed = parameters.nil? || (parameters.is_a?(Array) && parameters.all?(Hash))
        report(path, "invalid-file", "/parameters", "It is not a list of objects") unless listed
        wrong.any? || !listed
      end

      def mismatched?(path, controller_path, content, partial)
        return false unless content.is_a?(Hash)

        name = path.basename.to_s
        if partial && SchemaFile.operation?(content)
          report(path, "file-name-mismatch", "",
                 "The leading underscore means a partial, which holds a schema, but this holds an operation.\n" \
                 "Rename it to #{name.delete_prefix("_")}")
        elsif !partial && !SchemaFile.operation?(content) && content.keys.intersect?(SCHEMA_KEYS)
          report(path, "file-name-mismatch", "",
                 "Without a leading underscore this is the operation of #{controller_path}##{SchemaFile.action_name(name)}, but it holds a schema.\n" \
                 "Rename it to _#{name} to make it a partial")
        end
      end

      def check_common_responses(path, controller_path)
        content = SchemaFile.parse(path)
        if content.is_a?(Hash) && content.keys.intersect?(SCHEMA_KEYS + %w[parameters requestBody responses])
          @mismatched << relative(path)
          return report(path, "file-name-mismatch", "",
                        "This name is for the responses that all operations in the directory and below have, by status. " \
                        "Write those at the top, or rename the file")
        end

        Subschemas.of_operation("responses" => CommonResponses.parse(path)).each do |schema, pointer|
          check_schema(path, schema, pointer.delete_prefix("/responses"), nil)
        end
        PartialSchemas.check_common(path, controller_path)
      end

      # The common responses are in `operation` already.
      def check_bad_request(path, operation)
        return unless operation["responses"].is_a?(Hash) && [operation["requestBody"], operation["parameters"]].any?(&:present?)
        return if CommonResponses.declared?(operation["responses"], "400")

        report(path, "undeclared-400", "/responses",
               "It takes parameters or a body, but doesn't declare the status 400 for those that are invalid")
      end

      def check_reserved_name(path)
        name = SchemaFile.action_name(path.basename.to_s)
        return unless RESERVED_NAMES.include?(name)

        report(path, "reserved-name", "", "A later version may give the name #{name} a meaning of its own, as _responses has. Rename the partial")
      end

      def check_partial(path, content)
        check_schema(path, content, "", content.is_a?(Hash) ? content["$defs"] : nil)
      end

      def check_operation(path, controller_path, operation)
        check_keys(path, operation, OPERATION_KEYS, "", "an operation has no such field")
        Subschemas.of_operation(operation).each { |schema, pointer| check_schema(path, schema, pointer, operation["$defs"]) }

        action = SchemaFile.action_name(path.basename.to_s)
        routes = @inspector.find_routes(controller_path, action)
        return report(path, "no-route", "", "No route leads to #{controller_path}##{action}") if routes.empty?

        check_path_parameters(path, operation, routes)
      end

      def check_schema(path, root, pointer, defs)
        errors = JSONSchemer.draft202012.validate(root).reject do |error|
          # Reading the file refuses such a `pattern`, and says why.
          error["schema"].is_a?(Hash) && error["schema"]["format"] == "regex" && error["data"].is_a?(String)
        end
        # A wrong `type` fails both that it is a name and that it is a list of them.
        errors.uniq { |error| error["data_pointer"] }.each do |error|
          message = error["error"].sub(/\A(\w+(?: \w+)*) at (?:`[^`]*`|root)/, "The \\1")
          report(path, "invalid-schema", pointer + error["data_pointer"], message)
        end

        own = root.is_a?(Hash) ? root["$defs"] : nil
        known = [defs, own].grep(Hash).reduce({}, :merge)
        Subschemas.each(root, pointer) do |schema, at|
          check_keys(path, schema, KEYWORDS, at, "JSON Schema has no such keyword, so it is ignored")
          check_ref(path, schema["$ref"], at, known)
          check_required(path, schema, at)
        end
      end

      def check_keys(path, object, known, pointer, reason)
        (object.keys.map(&:to_s) - known).reject { |key| key.start_with?("x-") }.each do |key|
          hint = REPLACEMENTS[key] if known.equal?(KEYWORDS)
          hint ||= did_you_mean(key, known)
          report(path, "unknown-keyword", Subschemas.join(pointer, key), ["#{key.inspect}: #{reason}", hint].compact.join(". "))
        end
      end

      def did_you_mean(name, candidates)
        return unless defined?(DidYouMean::SpellChecker)

        match = DidYouMean::SpellChecker.new(dictionary: candidates).correct(name).first
        "Did you mean #{match.inspect}?" if match
      end

      # A partial that doesn't exist is found by reading the file.
      def check_ref(path, ref, pointer, defs)
        return unless ref.is_a?(String)

        at = Subschemas.join(pointer, "$ref")
        message = unresolved(ref, defs)
        return unless message

        @unresolved << [relative(path), ref]
        report(path, "unresolved-ref", at, message)
      end

      def unresolved(ref, defs)
        name = Definitions.name_in(ref)
        if name
          ["#{name.inspect} is not defined in $defs", did_you_mean(name, defs.keys)].compact.join(". ") unless defs.key?(name)
        elsif ref == "#" || ref.start_with?("#/")
          "#{ref.inspect} doesn't lead to $defs. Only \"#/$defs/<name>\" and partials can be referred to"
        elsif !ref.start_with?("#") && !ref.match?(PartialSchemas::URI_SCHEME) && !ref.split("#").first.to_s.match?(SchemaFile::EXTENSION_PATTERN)
          "#{ref.inspect} is not the name of a schema file, such as \"./_user.schema.yaml\""
        end
      end

      def check_required(path, schema, pointer)
        properties = schema["properties"]
        # Another schema about the same value may have it.
        return if !properties.is_a?(Hash) || !schema["required"].is_a?(Array) || schema.keys.intersect?(%w[$ref allOf anyOf oneOf if])

        (schema["required"].grep(String) - properties.keys).each do |name|
          report(path, "required-not-listed", Subschemas.join(pointer, "required"),
                 ["#{name.inspect} is required, but not in properties", did_you_mean(name, properties.keys)].compact.join(". "))
        end
      end

      # One route that has exactly the declared parameters is enough. The others are left to
      # the client, as with `/items` and `/users/{user_id}/items`.
      def check_path_parameters(path, operation, routes)
        parameters = Subschemas.parameters(operation).select { |parameter, _| parameter.is_a?(Hash) && parameter["in"] == "path" }
        declared = parameters.map { |parameter, pointer| [parameter["name"].to_s, pointer] }
        names = declared.map(&:first)
        return if routes.any? { |route| (names - names_in(route[:path])).empty? && (required_names_in(route[:path]) - names).empty? }

        route = routes.first[:path]
        missing = required_names_in(route) - names
        inside = names_in(route)
        wrong = declared.reject { |parameter| inside.include?(parameter.first) }
        wrong.each do |name, pointer|
          hint = missing.one? ? "Did you mean #{missing.first.inspect}?" : did_you_mean(name, missing)
          report(path, "path-parameter", pointer, ["#{name.inspect} is not in the path #{route}", hint].compact.join(". "))
        end
        return if wrong.any?

        missing.each { |name| report(path, "path-parameter", "/parameters", "The path #{route} has #{name.inspect}, which the schema doesn't declare") }
      end

      def names_in(route)
        route.scan(/[{*](\w+)/).flatten
      end

      def required_names_in(route)
        route = route.gsub(/\([^()]*\)/, "") while route.match?(/\([^()]*\)/)
        names_in(route)
      end

      # Only where schemas are in use: beside another of the controller, or in a document.
      def check_missing_schemas
        described = files.reject { |path, _| path.basename.to_s.start_with?("_") }
                         .map { |path, controller_path| [controller_path, SchemaFile.action_name(path.basename.to_s)] }
        controllers = described.map(&:first).uniq
        documented = @configuration.documents.flat_map(&:controllers)

        (@inspector.actions - described).each do |controller_path, action|
          next if FORM_PAGES.include?(action)
          next unless controllers.include?(controller_path) || documented.any? { |prefix| "#{controller_path}/".start_with?("#{prefix}/") }

          report(@root.join(SchemaFile.expected_path(controller_path, action)), "missing-schema", "",
                 "#{controller_path}##{action} has a route, but no schema file")
        end
      end

      def check_documents
        # No document can be built from such files. They are reported themselves.
        return if @found.any? { |problem| %w[invalid-file file-name-mismatch].include?(problem.id) }

        named = @configuration.documents
        all = @root.join("public/openapi/openapi.json")
        if named.any? && all.file?
          report(all, "stale-document", "", "`precompile` writes no document here since `config.document` defines several. Delete it")
        end

        documents = named.empty? ? [@configuration.find_document(nil)] : named
        documents.each { |document| check_document(document) }
      end

      def check_document(document)
        path = @root.join(*["public/openapi", document.name, "openapi.json"].compact)
        return unless path.file?

        differences = differences(parse_json(path), current(document))
        return if differences.empty?

        command = ["DOCUMENT=#{document.name}", "bin/rails"].last(document.name ? 2 : 1).join(" ")
        report(path, "stale-document", "", [*differences, "Run `#{command} action_controller_openapi:precompile`"].join("\n"))
      rescue InvalidSchemaFileError
        # Of an engine's file, which is not the application's to fix.
      end

      def current(document)
        JSON.parse(DocumentBuilder.new(
          view_paths: @view_paths, info: document.info, security_schemes: document.security_schemes, controllers: document.controllers
        ).to_json)
      end

      def parse_json(path)
        JSON.parse(path.read)
      rescue JSON::ParserError
        nil
      end

      def differences(written, current)
        return ["It is not an OpenAPI document"] unless written.is_a?(Hash) && written["paths"].is_a?(Hash)

        old = operations(written)
        new = operations(current)
        {
          "Missing" => new.keys - old.keys,
          "No longer there" => old.keys - new.keys,
          "Changed" => (new.keys & old.keys).reject { |key| new[key] == old[key] } +
            ((written.keys | current.keys) - ["paths"]).reject { |key| written[key] == current[key] }
        }.reject { |_, names| names.empty? }.map { |label, names| "#{label}: #{shorten(names).join(", ")}" }
      end

      # Another version of the gem or of the settings can change every operation.
      def shorten(names)
        names.size > MAX_NAMES ? [*names.first(MAX_NAMES), "and #{names.size - MAX_NAMES} more"] : names
      end

      def operations(document)
        document["paths"].flat_map do |path, methods|
          methods.is_a?(Hash) ? methods.map { |method, operation| ["#{method.upcase} #{path}", operation] } : []
        end.to_h
      end

      def check_routes_file
        path = @root.join(RouteExporter::FILE)
        return unless path.file?

        differences = RouteExporter.new(root: @root, view_paths: @view_paths).differences(path.read)
        return if differences.empty?

        report(path, "stale-routes", "", [*differences, "Run `bin/rails action_controller_openapi:routes`"].join("\n"))
      end
    end
  end
end
