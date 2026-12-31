module ActionController
  module OpenApi
    # The schema file formats: JSON, JSONC (JSON with comments and trailing
    # commas, e.g. for TypeScript tooling that cannot claim `.json` files)
    # and YAML. Earlier extensions win when several exist for one action.
    #
    # @api private
    module SchemaFile
      EXTENSIONS = %w[.schema.json .schema.jsonc .schema.yaml .schema.yml].freeze
      GLOB = "*.schema.{json,jsonc,yaml,yml}".freeze
      EXTENSION_PATTERN = /\.schema\.(?:jsonc?|ya?ml)\z/

      module_function

      def parse(path)
        content = path.read
        case path.extname
        when ".json"
          JSON.parse(content)
        when ".jsonc"
          JSONC.parse(content)
        when ".yaml", ".yml"
          parse_yaml(content)
        end
      rescue JSON::ParserError, Psych::Exception => e
        raise InvalidSchemaFileError.new(path, e.message.delete_prefix("(<unknown>): "))
      end

      # Keys are strings as they are written. YAML 1.1 has the status `200` as an
      # integer, and the property names `no` and `on` as booleans.
      def parse_yaml(content)
        stream = YAML.parse_stream(content)
        stream.grep(Psych::Nodes::Mapping).each do |mapping|
          mapping.children.each_slice(2) do |key, _value|
            next if !key.is_a?(Psych::Nodes::Scalar) || key.quoted || key.value == "<<"

            key.plain = false
            key.quoted = true
            key.style = Psych::Nodes::Scalar::DOUBLE_QUOTED
          end
        end
        YAML.safe_load(stream.to_yaml, permitted_classes: [Symbol])
      end
      private_class_method :parse_yaml

      # ("items", "show") => "app/views/items/show.schema.{json,jsonc,yaml,yml}"
      def expected_path(controller_path, action_name)
        extensions = EXTENSIONS.map { |ext| ext.delete_prefix(".schema.") }.join(",")
        "app/views/#{controller_path}/#{action_name}.schema.{#{extensions}}"
      end

      # Whether a file holds an operation. If not, it holds a schema, as a partial does.
      def operation?(content)
        content.is_a?(Hash) && %w[parameters requestBody responses].any? { |key| content.key?(key) }
      end

      # "show.schema.jsonc" => "show"
      def action_name(filename)
        filename.sub(EXTENSION_PATTERN, "")
      end
    end
  end
end
