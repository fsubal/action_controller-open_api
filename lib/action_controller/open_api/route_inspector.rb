module ActionController
  module OpenApi
    # Looks up the path and the HTTP method of an action in the Rails routes.
    #
    # @api private
    class RouteInspector
      def initialize
        @routes = Rails.application.routes.routes
      end

      def find_route(controller_path, action_name)
        route = find_routes(controller_path, action_name).first
        route if route && route[:method]
      end

      # Every route of the action, in the order of the routes file. `:method` is nil for
      # a route that takes any, and `get|post` for one with both.
      def find_routes(controller_path, action_name)
        routes = @routes.select do |r|
          requirements = r.requirements
          requirements[:controller] == controller_path && requirements[:action] == action_name
        end

        routes.map { |route| { path: convert_to_openapi_path(route.path.spec.to_s), method: extract_verb(route) } }
      end

      # The controller path and action of every route that leads to one.
      def actions
        @routes.map { |route| route.requirements.values_at(:controller, :action) }.select(&:all?).uniq
      end

      # Whether the document page's engine is mounted at `path`.
      def document_page_at?(path)
        @routes.any? do |route|
          app = route.app
          app = app.app if app.respond_to?(:app)
          app == DocumentPage::Engine && route.path.spec.to_s.chomp("/") == path
        end
      end

      private

      def convert_to_openapi_path(path)
        path = path.gsub(/\(\.?:?\w+\)/, "")
        path = path.gsub(/:(\w+)/, '{\1}')
        path = path.chomp("/") if path.length > 1
        path
      end

      def extract_verb(route)
        verb = route.verb
        case verb
        when String
          verb.downcase.presence
        when Regexp
          verb.source.gsub(/[\^$]/, "").downcase.presence
        else
          verb.to_s.downcase.presence
        end
      end
    end
  end
end
