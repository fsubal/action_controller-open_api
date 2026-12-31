module ActionController
  module OpenApi
    # Looks up a request's or response's media type in an OpenAPI `content` object.
    #
    # @api private
    module MediaType
      JSON = "application/json".freeze
      FORMS = ["multipart/form-data", "application/x-www-form-urlencoded"].freeze

      class << self
        # The key of `content` that declares `media_type`: by name, or else by the
        # narrowest range (`text/*` before `*/*`). nil if none does.
        def declared(content, media_type)
          media_type = media_type.to_s.downcase
          return if media_type.empty?

          content.keys.find { |key| normalize(key) == media_type } ||
            content.keys.select { |key| File.fnmatch?(normalize(key), media_type) }.max_by { |key| normalize(key).length }
        end

        # The schema of the content's JSON type, application/json before others.
        def json_schema(content)
          keys = content.keys.select { |key| json?(normalize(key)) }
          first_schema(content, keys.partition { |key| normalize(key) == JSON }.flatten)
        end

        def form_schema(content)
          first_schema(content, FORMS.flat_map { |form| content.keys.select { |key| normalize(key) == form } })
        end

        # `key` may have no value, as `text/csv:` does in YAML.
        def schema_of(content, key)
          content[key]["schema"] if content[key].is_a?(Hash)
        end

        # Whether it is JSON, including types such as application/problem+json.
        def json?(media_type)
          media_type = media_type.to_s
          media_type == JSON || media_type.end_with?("+json")
        end

        def form?(media_type)
          FORMS.include?(media_type.to_s)
        end

        private

        def first_schema(content, keys)
          keys.lazy.map { |key| schema_of(content, key) }.find(&:itself)
        end

        def normalize(declared)
          declared.split(";").first.to_s.strip.downcase
        end
      end
    end
  end
end
