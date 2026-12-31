module ActionController
  module OpenApi
    # Reads the body of a request, so that what is validated is what the action gets.
    #
    # @api private
    module RequestBody
      class << self
        # The values of the body: JSON as the client wrote it, and the fields of a form.
        #
        # `request_parameters` isn't used for JSON. Rails adds the copy of `wrap_parameters`
        # there, moves an array to `_json`, and leaves out types such as
        # `application/merge-patch+json`, which it doesn't parse.
        #
        # @raise [JSON::ParserError]
        def values(request)
          return request.request_parameters unless MediaType.json?(request.media_type)

          json = raw(request)
          json.empty? ? {} : JSON.parse(json)
        end

        def raw(request)
          body = request.body
          return "" unless body

          body.read.to_s.tap { body.rewind }
        end
      end
    end
  end
end
