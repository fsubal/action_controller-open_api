module ActionController
  module OpenApi
    # `x-model` and `x-column`, which tie a schema to a model for ModelCheck. They name
    # the application's classes, so they are left out of whatever is published.
    module ModelAnnotations
      MODEL = "x-model"
      COLUMN = "x-column"
      KEYS = [MODEL, COLUMN].freeze

      MEMBER = /["']?x-(?:model|column)["']?[ \t]*:\s*(?:"[^"\n]*"|'[^'\n]*'|[^\s,{}\[\]"'#]+)/
      LINE = %r{^[ \t]*#{MEMBER}[ \t]*,?[ \t]*(?:#[^\n]*|//[^\n]*)?\r?(?:\n|\z)}

      module_function

      # `value`, an operation or a schema, without them. A property, a header or a value in
      # a discriminator's mapping may have such a name, and an example such a key, which stay.
      def strip(value)
        case value
        when Hash
          value.except(*KEYS).to_h do |key, child|
            stripped =
              case Definitions.kind_of(key, child)
              when :literal, :discriminator then child
              when :named then child.transform_values { |member| strip(member) }
              else strip(child)
              end
            [key, stripped]
          end
        when Array then value.map { |child| strip(child) }
        else value
        end
      end

      # `text`, the content of the schema file at `path`, without them and otherwise as it
      # was written. Where they can't be cut out of the text, it is written anew, without
      # its comments.
      def strip_text(path, text)
        return text unless KEYS.any? { |key| text.include?(key) }

        source = text.dup.force_encoding(Encoding::UTF_8)
        content = SchemaFile.parse(path, source)
        expected = strip(content)
        return text if content == expected

        cut = [cut_members(source.gsub(LINE, "")), cut_members(source)].find { |candidate| parses_to?(path, candidate, expected) }
        cut || (path.extname.start_with?(".json") ? "#{JSON.pretty_generate(expected)}\n" : expected.to_yaml)
      end

      def cut_members(text)
        text.gsub(/#{MEMBER}\s*,\s*/, "").gsub(/\s*,\s*#{MEMBER}/, "").gsub(MEMBER, "")
      end
      private_class_method :cut_members

      def parses_to?(path, text, expected)
        SchemaFile.parse(path, text) == expected
      rescue InvalidSchemaFileError
        false
      end
      private_class_method :parses_to?
    end
  end
end
