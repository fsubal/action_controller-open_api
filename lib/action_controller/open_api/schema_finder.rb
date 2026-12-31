module ActionController
  module OpenApi
    # Finds the schema files of actions in the view paths.
    #
    # @api private
    class SchemaFinder
      @warned = {}

      class << self
        # `_show.schema.yaml` was once the name for `show.schema.yaml`. Now it is a
        # partial, which has a schema and no operation. Each file is reported once per
        # process, since development looks files up on every request.
        def warn_underscored(path)
          return if @warned[path.to_s] || CommonResponses.file?(path) || !operation?(path)

          @warned[path.to_s] = true
          warn "[action_controller-open_api] Ignored #{path}: an operation's schema file has no leading underscore. " \
               "Rename it to #{path.basename.to_s.delete_prefix("_")}"
        end

        private

        # A partial that can't be read is reported by the files that refer to it.
        def operation?(path)
          SchemaFile.operation?(SchemaFile.parse(path))
        rescue InvalidSchemaFileError
          false
        end
      end

      def initialize(view_paths)
        @view_paths = Array(view_paths).map { |p| Pathname(p.to_s) }
      end

      def find(controller_path, action_name)
        @view_paths.each do |view_path|
          SchemaFile::EXTENSIONS.each do |ext|
            path = view_path.join(controller_path, "#{action_name}#{ext}")
            return path if path.exist?
          end
          warn_underscored(view_path, controller_path, action_name)
        end
        nil
      end

      # `controllers` are controller paths, each with all that is below it, or nil for all.
      def find_all(controllers: nil)
        results = []
        @view_paths.each do |view_path|
          next unless view_path.exist?

          Dir.glob(view_path.join("**", SchemaFile::GLOB)).each do |file|
            path = Pathname(file)
            relative = path.relative_path_from(view_path)
            controller_path = relative.dirname.to_s
            next unless controllers.nil? || controllers.any? { |path| "#{controller_path}/".start_with?("#{path}/") }

            filename = relative.basename.to_s
            if filename.start_with?("_")
              self.class.warn_underscored(path)
              next
            end

            action_name = SchemaFile.action_name(filename)

            results << {
              path: path,
              controller_path: controller_path,
              action_name: action_name
            }
          end
        end
        results.uniq { |r| "#{r[:controller_path]}##{r[:action_name]}" }
      end

      private

      def warn_underscored(view_path, controller_path, action_name)
        SchemaFile::EXTENSIONS.each do |ext|
          path = view_path.join(controller_path, "_#{action_name}#{ext}")
          self.class.warn_underscored(path) if path.exist?
        end
      end
    end
  end
end
