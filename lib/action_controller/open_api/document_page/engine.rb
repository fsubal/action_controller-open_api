module ActionController
  module OpenApi
    # The page that shows the OpenAPI document with Redoc. See {Engine}.
    module DocumentPage
      # Serves the page at the path where it is mounted, and the document at `openapi.json` below it.
      # It has no authentication of its own.
      #
      # @example config/routes.rb
      #   mount ActionController::OpenApi::DocumentPage::Engine, at: "/openapi" if Rails.env.development?
      #
      # @example One of several documents, which {Configuration#document} defines
      #   mount ActionController::OpenApi::DocumentPage::Engine,
      #         at: "/openapi/public", as: :public_openapi, defaults: { document: :public }
      class Engine < ::Rails::Engine
        # @api private
        def self.find_root(from)
          Pathname.new(from)
        end

        isolate_namespace ActionController::OpenApi::DocumentPage
      end
    end
  end
end
