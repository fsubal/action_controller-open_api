module ActionController
  module OpenApi
    # Pairs each schema file with the routes of its action, for the TypeScript content mapper
    # (packages/content-mapper). A schema file is named by its path from the root, so the mapper
    # needs to know nothing of view paths or of how actions are named.
    #
    # @api private
    class RouteExporter
      FILE = "config/openapi_routes.json"
      # For a change that an older content mapper would misread. It ignores keys it doesn't know,
      # so a new one needs no new version.
      VERSION = 1
      METHODS = %w[GET POST PUT PATCH DELETE].freeze

      # What was left out: by file, the reasons.
      attr_reader :skipped

      def initialize(root:, view_paths:, controllers: nil)
        @root = Pathname(root.to_s)
        @controllers = controllers
        @skipped = {}
        @routes = build_routes(SchemaFinder.new(view_paths), RouteInspector.new)
      end

      def as_json
        { "version" => VERSION, "routes" => @routes }
      end

      def to_json
        "#{JSON.pretty_generate(as_json)}\n"
      end

      # What is out of date in `text`, the routes file as it is, or nil where there is none.
      # Only the content counts, so that a formatter may have its way with the file.
      def differences(text)
        return ["it does not exist"] unless text

        current = parse(text)
        return ["it is not a routes file of version #{VERSION}"] unless current

        (current.keys | @routes.keys).sort.reject { |file| current[file] == @routes[file] }.map do |file|
          "#{file}: #{describe(current[file])} in the file, #{describe(@routes[file])} in the application"
        end
      end

      private

      def parse(text)
        json = JSON.parse(text)
        json["routes"] if json.is_a?(Hash) && json["version"] == VERSION && json["routes"].is_a?(Hash)
      rescue JSON::ParserError
        nil
      end

      def describe(routes)
        return "no route" if routes.nil? || routes == []
        return routes.to_json unless routes.is_a?(Array) && routes.all?(Hash)

        routes.map { |route| "#{route["method"]} #{route["path"]}" }.join(", ")
      end

      def build_routes(finder, inspector)
        routes = finder.find_all(controllers: @controllers).each_with_object({}) do |entry, result|
          file = entry[:path].relative_path_from(@root).to_s
          # An engine's own views, which are not the application's to describe.
          next if file.start_with?("../")

          routes, reasons = callable(inspector.find_routes(entry[:controller_path], entry[:action_name]))
          reasons << "no route leads to #{entry[:controller_path]}##{entry[:action_name]}" if routes.empty? && reasons.empty?
          @skipped[file] = reasons if reasons.any?
          result[file] = routes if routes.any?
        end
        # Sorted, so that the file changes only where a route does.
        routes.sort.to_h
      end

      # The routes a client can call, one for each method, and why the others are left out.
      def callable(found)
        reasons = []
        routes = found.flat_map do |route|
          methods = route[:method].to_s.upcase.split("|")
          reason = problem(route[:path], methods)
          reasons << reason if reason
          reason ? [] : (methods & METHODS).map { |method| { "path" => route[:path], "method" => method } }
        end
        # `resources` routes an update by both, and they are one endpoint.
        patched = routes.select { |route| route["method"] == "PATCH" }.map { |route| route["path"] }
        routes = routes.reject { |route| route["method"] == "PUT" && patched.include?(route["path"]) }
        [routes.uniq, reasons]
      end

      def problem(path, methods)
        return "#{path} has an optional or a glob segment" if path.match?(/[(*]/)

        "#{path} has no method of #{METHODS.join(", ")}" unless methods.intersect?(METHODS)
      end
    end
  end
end
