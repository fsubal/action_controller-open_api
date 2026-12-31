module ActionController
  module OpenApi
    module DocumentPage
      # Serves the Redoc page and the document.
      #
      # @api private
      class DocumentsController < ::ActionController::Base
        before_action :set_document

        def show; end

        def schema
          builder = ::ActionController::OpenApi::DocumentBuilder.new(
            view_paths: view_paths,
            info: @document.info,
            security_schemes: @document.security_schemes,
            controllers: @document.controllers
          )

          render json: builder.as_json
        end

        private

        # From the `defaults` of the mount. `params` would also take it from the query,
        # which must not choose the document.
        def set_document
          @document = ::ActionController::OpenApi.configuration.find_document(request.path_parameters[:document])
        end
      end
    end
  end
end
