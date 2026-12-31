module ActionController
  module OpenApi
    # The Redoc page as one HTML file, with the document in it.
    #
    # @api private
    class StaticPage
      # `document` is the OpenAPI document as JSON.
      def initialize(document)
        @document = document
      end

      # `import` can't check the integrity hash, so it waits for the `<script>` that
      # does: `load` fires only if the hash matches, and `import` then reuses that module.
      def to_html
        <<~HTML
          <!DOCTYPE html>
          <html>
          <head>
            <title>API Documentation</title>
            <meta charset="utf-8"/>
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <style>
              body { margin: 0; padding: 0; }
            </style>
          </head>
          <body>
            <redoc></redoc>
            #{ActionController::OpenApi.configuration.redoc_script_tag}
            <script>
              var spec = #{ERB::Util.json_escape(@document)};
              document.getElementById('redoc-js').addEventListener('load', function () {
                import(this.src).then(function (redoc) {
                  redoc.init(spec, { disableTelemetry: true }, document.querySelector('redoc'));
                });
              });
            </script>
          </body>
          </html>
        HTML
      end
    end
  end
end
