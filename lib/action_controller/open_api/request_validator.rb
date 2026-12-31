module ActionController
  module OpenApi
    # Validates a request's parameters and body against an operation.
    #
    # @api private
    class RequestValidator
      attr_reader :schema

      def initialize(schema)
        @schema = schema
        @defs = schema["$defs"] || {}
      end

      def validate!(request)
        errors = []
        errors.concat(validate_parameters(schema, request)) if schema["parameters"]
        errors.concat(validate_request_body(schema, request)) if schema["requestBody"]

        raise RequestValidationError, errors if errors.any?
      end

      private

      def validate_parameters(schema, request)
        errors = []
        Array(schema["parameters"]).each do |param_schema|
          name = param_schema["name"]
          location = param_schema["in"]
          required = param_schema["required"]
          value = extract_param_value(request, name, location)

          if value.nil?
            if required
              errors << { "error" => "Missing required #{location} parameter: #{name}", "parameter" => name, "in" => location }
            end
            next
          end

          next unless param_schema["schema"]

          coerced = coerce(value, param_schema["schema"])
          param_errors = validate_with_json_schemer(coerced, param_schema["schema"])
          param_errors.each do |e|
            errors << { "error" => "Invalid #{location} parameter '#{name}': #{e["error"]}", "parameter" => name, "in" => location }
          end
        end
        errors
      end

      def extract_param_value(request, name, location)
        case location
        when "query"
          request.query_parameters[name]
        when "path"
          request.path_parameters[name.to_sym]&.to_s
        when "header"
          request.headers[name]
        when "cookie"
          request.cookie_jar[name]
        end
      end

      def validate_request_body(schema, request)
        request_body = schema["requestBody"]
        content = request_body["content"]
        return [] unless content

        if body_missing?(request)
          return request_body["required"] ? [{ "error" => "Missing required request body" }] : []
        end

        declared = MediaType.declared(content, request.media_type)
        if declared
          validate_declared_body(request, MediaType.schema_of(content, declared))
        else
          validate_undeclared_body(request, content)
        end
      end

      def validate_declared_body(request, body_schema)
        return [] unless body_schema
        return validate_json_body(request, body_schema) if MediaType.json?(request.media_type)
        return validate_form_body(request, body_schema) if MediaType.form?(request.media_type)

        []
      end

      # JSON and forms that are not declared are still validated. The client chooses the
      # type, so skipping would let any client avoid validation. Any other is refused:
      # the action would find no values in it. Reading it as JSON instead would also let
      # another site's page send it with the user's cookies, as browsers ask the server
      # (CORS) before they send JSON, but not before text/plain or a body without a type.
      def validate_undeclared_body(request, content)
        json_schema = MediaType.json_schema(content)
        form_schema = MediaType.form_schema(content)
        return [] unless json_schema || form_schema

        json = MediaType.json?(request.media_type)
        return undeclared_media_type(request) unless json || (!json_schema && MediaType.form?(request.media_type))

        json_schema ? validate_json_body(request, json_schema) : validate_form_body(request, form_schema)
      end

      def undeclared_media_type(request)
        media_type = request.media_type
        return [{ "error" => "Request body has no Content-Type" }] if media_type.to_s.empty?

        [{ "error" => "Request body is #{media_type}, which the schema does not declare" }]
      end

      # Rails may have read a form's body already, which then looks empty. A form
      # without fields is still a body, so its length counts too.
      def body_missing?(request)
        if MediaType.form?(request.media_type)
          return request.request_parameters.empty? && !request.content_length.to_i.positive?
        end

        first_byte = request.body&.read(1)
        request.body&.rewind
        first_byte.nil?
      end

      def validate_json_body(request, json_schema)
        validate_with_json_schemer(RequestBody.values(request), json_schema)
      rescue JSON::ParserError => e
        invalid_json(e)
      end

      def validate_form_body(request, form_schema)
        validate_with_json_schemer(coerce(RequestBody.values(request), form_schema), form_schema)
      rescue JSON::ParserError => e
        invalid_json(e)
      end

      def invalid_json(error)
        [{ "error" => "Invalid JSON in request body: #{error.message}" }]
      end

      def coerce(value, schema)
        ParameterCoercion.new(defs_for(schema)).coerce(value, schema)
      end

      # A schema's own `$defs` add to the operation's and shadow them.
      def defs_for(schema)
        @defs.merge(schema["$defs"] || {})
      end

      def validate_with_json_schemer(data, schema)
        schemer_schema = @defs.empty? ? schema : schema.merge("$defs" => defs_for(schema))
        # OpenAPI 3.1 schemas are JSON Schema 2020-12. Named here, so that an
        # application's own `JSONSchemer.configure` doesn't change the dialect. A `pattern`
        # is a JavaScript one, where `^` and `$` are the ends of the string, not of a line.
        schemer = JSONSchemer.schema(schemer_schema, meta_schema: JSONSchemer.draft202012, regexp_resolver: "ecma")
        schemer.validate(data).map do |error|
          { "error" => error["error"] || error["type"], "details" => error }
        end
      end
    end
  end
end
