module ActionController
  module OpenApi
    # Validates a response's status, media type and body against an operation.
    #
    # @api private
    class ResponseValidator
      attr_reader :schema

      def initialize(schema)
        @schema = schema
        @defs = schema["$defs"] || {}
      end

      # A response with a status or a media type that the schema doesn't declare
      # is an error, unless its media type is one of `requested_formats` (`request.formats`): then the
      # client asked for e.g. the HTML side of a `respond_to`, which an API
      # schema need not mention.
      def validate!(response, requested_formats: [])
        responses = schema["responses"]
        return unless responses

        return if requested_non_json?(response.media_type, requested_formats)

        status = response.status.to_s
        key = find_response_key(responses, status)
        unless key
          # An answer to a conditional GET (`stale?`), which any 200 may become.
          return if status == "304"
          return if response.media_type.nil? && page_requested?(requested_formats)

          raise ResponseValidationError, [{ "error" => undeclared_status_message(responses, status) }]
        end

        content = responses[key] && responses[key]["content"]
        return unless content

        json_schema = json_schema_for(content, response.media_type)
        return unless json_schema

        body = begin
          JSON.parse(response.body)
        rescue JSON::ParserError => e
          raise ResponseValidationError, [{ "error" => invalid_json_message(response.media_type, e) }]
        end

        errors = validate_with_json_schemer(body, json_schema)
        raise ResponseValidationError, errors if errors.any?
      end

      private

      # The schema to validate the body with as JSON. nil if the media type is
      # declared as something else.
      def json_schema_for(content, media_type)
        declared = MediaType.declared(content, media_type)
        return MediaType.json_schema(content) unless declared

        MediaType.schema_of(content, declared) if MediaType.json?(media_type)
      end

      # `*/*` is not a request for any type in particular. It is what `fetch`
      # sends by default, so HTML in reply to it is still reported.
      def requested_non_json?(media_type, requested_formats)
        return false if media_type.nil? || MediaType.json?(media_type)

        requested_formats.any? { |format| format == media_type }
      end

      # `redirect_to` and `head` may leave the media type unset, so what the client
      # asked for first decides whether the response is part of an HTML page.
      def page_requested?(requested_formats)
        format = requested_formats.first.to_s
        !["", "*/*"].include?(format) && !MediaType.json?(format)
      end

      def invalid_json_message(media_type, error)
        message = "Invalid JSON in response body: #{error.message}"
        return message if media_type.nil? || MediaType.json?(media_type)

        "#{message} (the response is #{media_type}, which the schema does not declare)"
      end

      # A key may have no value, as `204:` does in YAML, and still declares its status.
      def find_response_key(responses, status)
        [status, wildcard_status(status), "default"].find { |key| responses.key?(key) }
      end

      def undeclared_status_message(responses, status)
        declared = responses.empty? ? "none" : responses.keys.join(", ")
        "The response has status #{status}, which the schema does not declare (declared: #{declared})"
      end

      def wildcard_status(status)
        "#{status[0]}XX"
      end

      def validate_with_json_schemer(data, schema)
        schemer_schema = @defs.empty? ? schema : schema.merge("$defs" => @defs.merge(schema["$defs"] || {}))
        # OpenAPI 3.1 schemas are JSON Schema 2020-12. Named here, so that an
        # application's own `JSONSchemer.configure` doesn't change the dialect.
        schemer = JSONSchemer.schema(schemer_schema, meta_schema: JSONSchemer.draft202012, regexp_resolver: "ecma")
        schemer.validate(data).map do |error|
          { "error" => error["error"] || error["type"], "details" => error }
        end
      end
    end
  end
end
