module ActionController
  module OpenApi
    # Pairs each schema file with the route of its action, for the TypeScript content mapper
    # (packages/content-mapper). A schema file is named by its path from the root, so the mapper
    # needs to know nothing of view paths or of how actions are named.
    class RouteExporter
      FILE = "config/openapi_routes.json"
      METHODS = %w[GET POST PUT PATCH DELETE].freeze

      # The files left out, each with the reason.
      attr_reader :skipped

      def initialize(root:, view_paths:)
        @root = Pathname(root.to_s)
        @skipped = {}
        @routes = build_routes(SchemaFinder.new(view_paths), RouteInspector.new)
      end

      def as_json
        @routes
      end

      def to_json
        "#{JSON.pretty_generate(as_json)}\n"
      end

      private

      def build_routes(finder, inspector)
        routes = finder.find_all.each_with_object({}) do |entry, result|
          file = entry[:path].relative_path_from(@root).to_s
          # An engine's own views, which are not the application's to describe.
          next if file.start_with?("../")

          route = inspector.find_route(entry[:controller_path], entry[:action_name])
          reason = problem(route, "#{entry[:controller_path]}##{entry[:action_name]}")
          if reason
            @skipped[file] = reason
          else
            result[file] = { "path" => route[:path], "method" => route[:method].upcase }
          end
        end
        # Sorted, so that the file changes only where a route does.
        routes.sort.to_h
      end

      def problem(route, action)
        return "no route with a method leads to #{action}" unless route
        return "#{route[:path]} has an optional or a glob segment" if route[:path].match?(/[(*]/)

        "#{route[:method].upcase} is not a single supported method" unless METHODS.include?(route[:method].upcase)
      end
    end
  end
end
