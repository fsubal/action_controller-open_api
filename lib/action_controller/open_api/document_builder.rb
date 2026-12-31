module ActionController
  module OpenApi
    # Assembles the OpenAPI 3.1 document from the schema files and the routes.
    #
    # @api private
    class DocumentBuilder
      OPENAPI_VERSION = "3.1.0"
      METHODS = %w[get put post delete options head patch trace].freeze

      def initialize(view_paths:, info: nil, security_schemes: nil, controllers: nil, paths: nil)
        @view_paths = view_paths
        @info = info || default_info
        @security_schemes = security_schemes || {}
        @controllers = controllers
        @components = ComponentSchemas.new
        @paths = paths || build_paths
      end

      def as_json
        doc = { "openapi" => OPENAPI_VERSION, "info" => @info, "paths" => @paths }
        components = { "schemas" => @components.to_h, "securitySchemes" => @security_schemes }.reject { |_, members| members.empty? }
        doc["components"] = components if components.any?
        doc
      end

      def to_json
        JSON.pretty_generate(as_json)
      end

      private

      def default_info
        {
          "title" => "API Documentation",
          "version" => "1.0.0"
        }
      end

      def build_paths
        finder = SchemaFinder.new(@view_paths)
        inspector = RouteInspector.new

        found = finder.find_all(controllers: @controllers).filter_map do |entry|
          route = inspector.find_route(entry[:controller_path], entry[:action_name])
          next unless route

          schema = PartialSchemas.load(entry[:path], entry[:controller_path])
          [route, schema, entry] if schema
        end
        # Before any default, which must not take one that a later file has.
        @operation_ids = found.filter_map { |_, schema, _| schema["operationId"] }

        found.each_with_object({}) { |(route, schema, entry), paths| add_operation(paths, route, schema, entry) }
      end

      def add_operation(paths, route, schema, entry)
        operation = build_operation(schema, entry[:controller_path], entry[:action_name])
        path = document_path(route[:path], operation)

        # `match via: [:get, :post]` is one route with both.
        (route[:method].split("|") & METHODS).each_with_index do |method, index|
          paths[path] ||= {}
          paths[path][method] = index.zero? ? operation : operation.merge("operationId" => free_operation_id("#{operation["operationId"]}_#{method}"))
        end
      end

      # The whole operation, but for `$defs`, which move to the components.
      def build_operation(schema, controller_path, action_name)
        defs = schema["$defs"] || {}
        action = "#{controller_path}/#{action_name}"
        @components.add(defs, action)

        operation = schema.except("$defs")
        operation["parameters"] = operation["parameters"].map { |p| document_parameter(p, defs) } if operation["parameters"]
        operation = @components.rewrite(operation, defs, action)
        operation = { "operationId" => default_operation_id(controller_path, action_name) }.merge(operation) unless operation["operationId"]
        # Generators name classes after the tags.
        { "tags" => [controller_path] }.merge(operation)
      end

      # Code generators name methods after it. They make `apiV1ItemsShow` of
      # `api_v1_items_show`, but not of `api/v1/items#show` or `api.v1.items.show`.
      def default_operation_id(controller_path, action_name)
        free_operation_id("#{controller_path.tr("/", "_")}_#{action_name}")
      end

      # An operationId must be unique in the document, and `admin/items` and `admin_items`
      # have the same default.
      def free_operation_id(id)
        free = [id].chain((2..).lazy.map { |n| "#{id}#{n}" }).find { |candidate| !@operation_ids.include?(candidate) }
        @operation_ids << free
        free
      end

      # Rails reads an array from `ids[]=1&ids[]=2`, which OpenAPI can only say by the
      # parameter's name, and an object from `filter[name]=a`, which is `deepObject`.
      # A parameter that asks for another style keeps it.
      def document_parameter(parameter, defs)
        name = parameter["name"].to_s
        return parameter unless parameter["in"] == "query" && !name.end_with?("[]")
        return parameter unless ["form", nil].include?(parameter["style"]) && parameter["explode"] != false

        schema = parameter["schema"]
        own_defs = schema.is_a?(Hash) ? schema["$defs"] || {} : {}
        case ParameterCoercion.new(defs.merge(own_defs)).only_type(schema)
        when "array" then parameter.merge("name" => "#{name}[]")
        when "object" then parameter.key?("style") ? parameter : parameter.merge("style" => "deepObject", "explode" => true)
        else parameter
        end
      end

      # OpenAPI has no optional segments. `(/:locale)/items` becomes `/items`, or
      # `/{locale}/items` if the schema declares that path parameter.
      def document_path(path, operation)
        declared = Array(operation["parameters"]).select { |p| p["in"] == "path" }.map { |p| p["name"] }
        path = path.gsub(/\*(\w+)/, '{\1}')
        optional = /\(([^()]*)\)/
        while path.match?(optional)
          path = path.gsub(optional) do
            segment = Regexp.last_match(1)
            names = segment.scan(/\{(\w+)\}/).flatten
            names.any? && (names - declared).empty? ? segment : ""
          end
        end
        path.empty? ? "/" : path
      end
    end
  end
end
