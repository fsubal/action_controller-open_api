module ActionController
  module OpenApi
    # Reads `_responses.schema.yaml`, the responses that every operation in its directory
    # and below has, by status, unless the operation declares them itself.
    #
    # The content mapper adds the same ones. Both are tested with spec/fixtures/common_responses.
    #
    # @api private
    module CommonResponses
      NAME = "_responses"
      STATUS = /\A(?:[1-5](?:\d\d|XX)|default)\z/

      module_function

      def file?(path)
        SchemaFile.action_name(Pathname(path.to_s).basename.to_s) == NAME
      end

      # The nearest file, from `directory` up to the view path. Those further up don't count.
      def find(directory, view_path)
        directory.ascend do |parent|
          SchemaFile::EXTENSIONS.each do |extension|
            path = parent.join("#{NAME}#{extension}")
            return path if path.file?
          end
          break if parent == view_path
        end
        nil
      end

      def parse(path)
        content = SchemaFile.parse(path)
        raise InvalidSchemaFileError.new(path, "it holds no responses by status, or {} for none") unless content.is_a?(Hash)

        responses = content.reject { |key, _| key.start_with?("x-") }
        responses.each do |status, response|
          raise InvalidSchemaFileError.new(path, "#{status.inspect} is not a status, such as 404, 4XX or default") unless status.match?(STATUS)
          raise InvalidSchemaFileError.new(path, "the response #{status} is not an object") unless response.nil? || response.is_a?(Hash)
        end
      end

      # Those of `common` that `own`, an operation's responses, doesn't cover.
      def missing_from(own, common)
        common.reject { |status, _| declared?(own, status) }
      end

      # A class such as `4XX` covers its statuses, and `default` covers all.
      def declared?(responses, status)
        [status, "#{status[0]}XX", "default"].any? { |key| responses.key?(key) }
      end
    end
  end
end
