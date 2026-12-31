module ActionController
  module OpenApi
    # Finds, reads and caches the schema file of an action.
    #
    # @api private
    class SchemaResolver
      # With `cache: false`, schema files are read again on every call, so that
      # edited, added and removed files take effect without a restart.
      def initialize(cache: true)
        @cache = cache ? {} : nil
      end

      def resolve(controller_path, action_name, view_paths)
        return load(controller_path, action_name, view_paths) unless @cache

        # View paths can differ per request (e.g. `prepend_view_path` in a before_action).
        cache_key = [controller_path, action_name, Array(view_paths).map(&:to_s)]
        return @cache[cache_key] if @cache.key?(cache_key)

        @cache[cache_key] = load(controller_path, action_name, view_paths)
      end

      private

      def load(controller_path, action_name, view_paths)
        path = SchemaFinder.new(view_paths).find(controller_path, action_name)
        path ? PartialSchemas.load(path, controller_path) : nil
      end
    end
  end
end
