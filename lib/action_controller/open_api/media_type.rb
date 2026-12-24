module ActionController
  module OpenApi
    # Looks up a request's or response's media type in an OpenAPI `content` object.
    module MediaType
      JSON = "application/json".freeze

      class << self
        # Whether `content` declares `media_type` as something other than
        # application/json, by name or by a range such as `text/*`.
        def declared_besides_json?(content, media_type)
          media_type = media_type.to_s
          return false if media_type.empty? || media_type == JSON

          content.keys.any? { |declared| File.fnmatch?(normalize(declared), media_type) }
        end

        # Whether it is JSON, including types such as application/problem+json.
        def json?(media_type)
          media_type = media_type.to_s
          media_type == JSON || media_type.end_with?("+json")
        end

        private

        def normalize(declared)
          declared.split(";").first.to_s.strip.downcase
        end
      end
    end
  end
end
