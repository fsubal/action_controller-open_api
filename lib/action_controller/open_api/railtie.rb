require "action_controller/open_api/document_page/engine"

module ActionController
  module OpenApi
    class Railtie < Rails::Railtie
      railtie_name :action_controller_open_api

      initializer "action_controller_open_api.initialize" do |app|
        ActiveSupport.on_load(:action_controller) do
          include ActionController::OpenApi::ControllerMethods

          # `cache_classes` is false when code reloading is enabled, also when
          # that is set through `enable_reloading` (Rails 7.1+).
          self._openapi_schema_resolver = SchemaResolver.new(cache: app.config.cache_classes)
        end
      end

      rake_tasks do
        load "action_controller/open_api/tasks/action_controller_openapi.rake"
      end
    end
  end
end
