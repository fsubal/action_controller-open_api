require "spec_helper"
require "rails"
require "action_controller/open_api/railtie"

RSpec.describe ActionController::OpenApi::Railtie do
  it "answers a refused request with 400, and leaves the server's own errors at 500" do
    responses = described_class.config.action_dispatch.rescue_responses

    expect(responses[ActionController::OpenApi::RequestValidationError.name]).to eq :bad_request
    expect(responses).not_to include(ActionController::OpenApi::ResponseValidationError.name)
  end

  describe "the initializer" do
    def resolver_for(cache_classes:)
      controller_class = Class.new
      allow(ActiveSupport).to receive(:on_load).with(:action_controller) do |&block|
        controller_class.class_eval(&block)
      end

      app = double("app", config: double("config", cache_classes: cache_classes))
      initializer = described_class.initializers.find { |i| i.name == "action_controller_open_api.initialize" }
      initializer.bind(described_class.instance).run(app)

      controller_class._openapi_schema_resolver
    end

    before { allow(ActionController::OpenApi::SchemaResolver).to receive(:new).and_call_original }

    it "does not cache schemas where code reloading is enabled" do
      resolver_for(cache_classes: false)

      expect(ActionController::OpenApi::SchemaResolver).to have_received(:new).with(cache: false)
    end

    it "caches schemas otherwise" do
      resolver_for(cache_classes: true)

      expect(ActionController::OpenApi::SchemaResolver).to have_received(:new).with(cache: true)
    end
  end
end
