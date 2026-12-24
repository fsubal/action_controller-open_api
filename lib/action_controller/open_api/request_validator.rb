module ActionController
  module OpenApi
    class RequestValidator
      FORM_MEDIA_TYPES = ["application/x-www-form-urlencoded", "multipart/form-data"].freeze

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

          resolved = resolve_schema(param_schema["schema"])
          coerced = coerce_value(value, resolved)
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

      def resolve_schema(schema)
        ref = schema["$ref"]
        return schema unless ref&.start_with?("#/$defs/")

        name = ref.delete_prefix("#/$defs/")
        @defs[name] || schema
      end

      def coerce_value(value, schema)
        type = schema["type"]
        case type
        when "integer"
          Integer(value, exception: false) || value
        when "number"
          Float(value, exception: false) || value
        when "boolean"
          case value
          when "true" then true
          when "false" then false
          else value
          end
        when "array"
          Array(value)
        else
          value
        end
      end

      def validate_request_body(schema, request)
        request_body = schema["requestBody"]
        content = request_body["content"]
        return [] unless content

        json_schema = content.dig("application/json", "schema")
        form_schema = content.dig("multipart/form-data", "schema")

        # A media type that is not declared is still validated as JSON. The client
        # chooses it, so skipping would let any client avoid validation.
        if json_schema && !MediaType.declared_besides_json?(content, request.media_type)
          validate_json_body(request, json_schema)
        elsif form_schema && (json_schema.nil? || request.media_type == "multipart/form-data")
          validate_form_body(request, form_schema)
        else
          []
        end
      end

      def validate_json_body(request, json_schema)
        if form_submitted?(request)
          return [{ "error" => "Request body is #{request.media_type}, which the schema does not declare" }]
        end

        # Rack 3 allows `rack.input` to be nil when there is no body.
        raw = request.body&.read.to_s
        request.body&.rewind
        body = JSON.parse(raw.empty? ? "{}" : raw)
        validate_with_json_schemer(body, json_schema)
      rescue JSON::ParserError => e
        [{ "error" => invalid_json_message(request.media_type, e) }]
      end

      # Rails may have read a form's body already, which then looks empty here and
      # would pass as `{}`. Clients also send these types with no body at all.
      def form_submitted?(request)
        FORM_MEDIA_TYPES.include?(request.media_type) && request.request_parameters.any?
      end

      def invalid_json_message(media_type, error)
        message = "Invalid JSON in request body: #{error.message}"
        return message if media_type.to_s.empty? || MediaType.json?(media_type)

        "#{message} (the request is #{media_type}, which the schema does not declare)"
      end

      def validate_form_body(request, form_schema)
        params = request.request_parameters.transform_values do |v|
          uploaded_file?(v) ? "" : v
        end
        validate_with_json_schemer(params, form_schema)
      end

      def uploaded_file?(value)
        value.respond_to?(:original_filename)
      end

      def validate_with_json_schemer(data, schema)
        schemer_schema = @defs.empty? ? schema : schema.merge("$defs" => @defs.merge(schema["$defs"] || {}))
        # OpenAPI 3.1 schemas are JSON Schema 2020-12. Named here, so that an
        # application's own `JSONSchemer.configure` doesn't change the dialect.
        schemer = JSONSchemer.schema(schemer_schema, meta_schema: JSONSchemer.draft202012)
        schemer.validate(data).map do |error|
          { "error" => error["error"] || error["type"], "details" => error }
        end
      end
    end
  end
end
