module ActionController
  module OpenApi
    class ResponseValidator
      attr_reader :schema

      def initialize(schema)
        @schema = schema
        @defs = schema["$defs"] || {}
      end

      # A response in a media type that the schema doesn't declare is an error,
      # unless it is one of `requested_formats` (`request.formats`): then the
      # client asked for e.g. the HTML side of a `respond_to`, which an API
      # schema need not mention.
      def validate!(response, requested_formats: [])
        responses = schema["responses"]
        return unless responses

        status = response.status.to_s
        response_schema = find_response_schema(responses, status)
        return unless response_schema

        content = response_schema["content"]
        return unless content

        json_schema = content.dig("application/json", "schema")
        return unless json_schema
        return if MediaType.declared_besides_json?(content, response.media_type)
        return if requested_non_json?(response.media_type, requested_formats)

        body = begin
          JSON.parse(response.body)
        rescue JSON::ParserError => e
          raise ResponseValidationError, [{ "error" => invalid_json_message(response.media_type, e) }]
        end

        errors = validate_with_json_schemer(body, json_schema)
        raise ResponseValidationError, errors if errors.any?
      end

      private

      # `*/*` is not a request for any type in particular. It is what `fetch`
      # sends by default, so HTML in reply to it is still reported.
      def requested_non_json?(media_type, requested_formats)
        return false if media_type.nil? || MediaType.json?(media_type)

        requested_formats.any? { |format| format == media_type }
      end

      def invalid_json_message(media_type, error)
        message = "Invalid JSON in response body: #{error.message}"
        return message if media_type.nil? || MediaType.json?(media_type)

        "#{message} (the response is #{media_type}, which the schema does not declare)"
      end

      def find_response_schema(responses, status)
        responses[status] ||
          responses[wildcard_status(status)] ||
          responses["default"]
      end

      def wildcard_status(status)
        "#{status[0]}XX"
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
