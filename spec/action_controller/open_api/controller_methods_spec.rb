require "spec_helper"
require "stringio"
require "action_controller"
require "action_dispatch"

RSpec.describe ActionController::OpenApi::ControllerMethods do
  let(:schema) do
    {
      "parameters" => [
        { "name" => "id", "in" => "path", "required" => true, "schema" => { "type" => "integer" } }
      ],
      "responses" => {
        "200" => {
          "content" => {
            "application/json" => {
              "schema" => {
                "type" => "object",
                "required" => ["id", "name"],
                "properties" => {
                  "id" => { "type" => "integer" },
                  "name" => { "type" => "string" }
                }
              }
            }
          }
        }
      }
    }
  end

  let(:resolver) { instance_double(ActionController::OpenApi::SchemaResolver) }
  let(:controller_class) do
    klass = Class.new do
      include ActionController::OpenApi::ControllerMethods

      attr_accessor :controller_path_value, :action_name_value, :view_paths_value,
                    :request, :response

      def controller_path
        @controller_path_value
      end

      def action_name
        @action_name_value
      end

      def view_paths
        @view_paths_value
      end

      public :validate_by_openapi_schema!, :openapi_body_params, :openapi_query_params
    end
    klass
  end

  let(:controller) { controller_class.new }

  before do
    controller.controller_path_value = "items"
    controller.action_name_value = "show"
    controller.view_paths_value = ["/app/views"]
    controller_class._openapi_schema_resolver = resolver
  end

  describe "#openapi_body_params and #openapi_query_params" do
    context "when no schema exists" do
      before { allow(resolver).to receive(:resolve).and_return(nil) }

      it "raises MissingSchemaError" do
        %i[openapi_body_params openapi_query_params].each do |name|
          expect { controller.public_send(name) }.to raise_error(
            ActionController::OpenApi::MissingSchemaError,
            /items#show/
          )
        end
      end
    end

    context "when schema exists" do
      let(:operation) do
        {
          "parameters" => [
            { "name" => "id", "in" => "path", "schema" => { "type" => "integer" } },
            { "name" => "locale", "in" => "query", "schema" => { "type" => "string" } },
            { "name" => "notify", "in" => "query", "schema" => { "type" => "boolean" } }
          ],
          "requestBody" => {
            "content" => {
              "application/json" => {
                "schema" => {
                  "type" => "object",
                  "properties" => {
                    "id" => { "type" => "integer" },
                    "name" => { "type" => "string" },
                    "locale" => { "type" => "string" }
                  }
                }
              }
            }
          }
        }
      end

      def request_with(body: {}, query: {})
        double("request",
          media_type: "application/json", path_parameters: { id: "1" },
          body: StringIO.new(JSON.generate(body)), query_parameters: query
        )
      end

      before { allow(resolver).to receive(:resolve).and_return(operation) }

      it "permits what the schema declares in each place, also under the same name" do
        controller.request = request_with(
          body: { "name" => "widget", "locale" => "ja", "extra" => "ignored" },
          query: { "notify" => "true", "locale" => "en", "extra" => "ignored" }
        )

        expect(controller.openapi_body_params).to be_permitted
        expect(controller.openapi_body_params.to_h).to eq("name" => "widget", "locale" => "ja")
        expect(controller.openapi_query_params).to be_permitted
        expect(controller.openapi_query_params.to_h).to eq("notify" => "true", "locale" => "en")
      end

      it "takes a declared id from the body, never from the path" do
        controller.request = request_with(body: { "name" => "widget" })
        expect(controller.openapi_body_params.to_h).to eq("name" => "widget")

        controller.request = request_with(body: { "id" => 2 })
        expect(controller.openapi_body_params.to_h).to eq("id" => 2)
      end

      it "is empty for a place that the schema doesn't declare" do
        allow(resolver).to receive(:resolve).and_return({ "responses" => {} })
        controller.request = request_with

        expect(controller.openapi_body_params.to_h).to eq({})
        expect(controller.openapi_query_params.to_h).to eq({})
      end
    end
  end

  describe "#openapi_body_params in a real controller" do
    let(:schema) do
      item = { "type" => "object", "properties" => { "name" => { "type" => "string" } } }
      { "requestBody" => { "content" => { "application/json" => { "schema" => item } } } }
    end
    let(:items_controller) do
      Class.new(ActionController::Base) do
        include ActionController::OpenApi::ControllerMethods

        skip_forgery_protection
        wrap_parameters format: [:json], name: "item"

        def self.name
          "ItemsController"
        end

        def create
          params = openapi_body_params
          permitted = Array(params.is_a?(Array) ? params : [params]).all?(&:permitted?)
          render json: { params: params, permitted: permitted }
        end
      end
    end

    before do
      items_controller._openapi_schema_resolver = resolver
      allow(resolver).to receive(:resolve).and_return(schema)
    end

    around do |example|
      original = ActionController::Parameters.action_on_unpermitted_parameters
      ActionController::Parameters.action_on_unpermitted_parameters = :raise
      example.run
    ensure
      ActionController::Parameters.action_on_unpermitted_parameters = original
    end

    def post(body, type = "application/json")
      env = Rack::MockRequest.env_for("/items", method: "POST", input: body, "CONTENT_TYPE" => type)
      JSON.parse(items_controller.action(:create).call(env).last.each.to_a.join)
    end

    def content
      schema["requestBody"]["content"]
    end

    it "doesn't report the copy of wrap_parameters as unpermitted" do
      expect(post('{"name": "a"}')).to eq("params" => { "name" => "a" }, "permitted" => true)
    end

    it "reports the same key if the client sent it" do
      expect { post('{"name": "a", "item": {}}') }.to raise_error(ActionController::UnpermittedParameters, /item/)
    end

    it "returns an array for one" do
      content["application/json"]["schema"] = { "type" => "array", "items" => content["application/json"]["schema"] }

      expect(post('[{"name": "a"}, {"name": "b"}]')).to eq("params" => [{ "name" => "a" }, { "name" => "b" }], "permitted" => true)
      expect { post('[{"name": "a", "admin": true}]') }.to raise_error(ActionController::UnpermittedParameters, /admin/)
    end

    it "reads JSON types that Rails doesn't parse" do
      content["application/merge-patch+json"] = content.delete("application/json")

      expect(post('{"name": "a"}', "application/merge-patch+json")["params"]).to eq("name" => "a")
      expect { post("{", "application/merge-patch+json") }.to raise_error(ActionDispatch::Http::Parameters::ParseError)
    end

    it "is empty without a body" do
      expect(post("")["params"]).to eq({})
    end
  end

  describe "#validate_by_openapi_schema!" do
    context "when no schema exists" do
      before do
        allow(resolver).to receive(:resolve).and_return(nil)
      end

      it "yields without validation" do
        called = false
        controller.validate_by_openapi_schema! { called = true }

        expect(called).to be true
      end
    end

    context "when schema exists" do
      before do
        allow(resolver).to receive(:resolve).and_return(schema)
      end

      it "validates request, yields, then validates response" do
        body_io = StringIO.new("")
        controller.request = double("request",
          query_parameters: {}, path_parameters: { id: "1" },
          headers: {}, cookie_jar: {}, body: body_io, formats: []
        )
        controller.response = double("response",
          status: 200, body: '{"id": 1, "name": "Test"}'
        )

        call_order = []
        allow_any_instance_of(ActionController::OpenApi::RequestValidator)
          .to receive(:validate!) { call_order << :request }
        allow_any_instance_of(ActionController::OpenApi::ResponseValidator)
          .to receive(:validate!) { call_order << :response }

        controller.validate_by_openapi_schema! { call_order << :yield }

        expect(call_order).to eq [:request, :yield, :response]
      end

      it "raises RequestValidationError before yielding" do
        body_io = StringIO.new("")
        controller.request = double("request",
          query_parameters: {}, path_parameters: {},
          headers: {}, cookie_jar: {}, body: body_io, formats: []
        )

        yielded = false
        expect {
          controller.validate_by_openapi_schema! { yielded = true }
        }.to raise_error(ActionController::OpenApi::RequestValidationError)

        expect(yielded).to be false
      end

      it "raises ResponseValidationError after yielding" do
        body_io = StringIO.new("")
        controller.request = double("request",
          query_parameters: {}, path_parameters: { id: "1" },
          headers: {}, cookie_jar: {}, body: body_io, formats: []
        )
        controller.response = double("response",
          status: 200, body: '{"bad": "data"}', media_type: "application/json", committed?: true
        )

        yielded = false
        expect {
          controller.validate_by_openapi_schema! { yielded = true }
        }.to raise_error(ActionController::OpenApi::ResponseValidationError)

        expect(yielded).to be true
      end
    end
  end

  describe "validating only one side in a real controller" do
    def build_controller(&callbacks)
      controller_class = Class.new(ActionController::Base) do
        include ActionController::OpenApi::ControllerMethods

        def self.name
          "ItemsController"
        end

        def show
          render json: { bad: "data" }
        end
      end
      controller_class.class_eval(&callbacks)
      allow(resolver).to receive(:resolve).and_return(schema)
      controller_class._openapi_schema_resolver = resolver
      controller_class
    end

    def get_show(controller_class, id)
      env = Rack::MockRequest.env_for("/items/#{id}", "action_dispatch.request.path_parameters" => { id: id })
      controller_class.action(:show).call(env)
    end

    it "validates the request alone as a before_action" do
      controller_class = build_controller { before_action :validate_request_by_openapi_schema! }

      expect(get_show(controller_class, "1").first).to eq 200
      expect { get_show(controller_class, "abc") }.to raise_error(ActionController::OpenApi::RequestValidationError)
    end

    it "validates the response alone as an after_action" do
      controller_class = build_controller { after_action :validate_response_by_openapi_schema! }

      expect { get_show(controller_class, "abc") }.to raise_error(ActionController::OpenApi::ResponseValidationError)
    end
  end

  describe "rescuing ResponseValidationError in a real controller" do
    let(:rails_controller_class) do
      Class.new(ActionController::Base) do
        include ActionController::OpenApi::ControllerMethods

        def self.name
          "ItemsController"
        end

        around_action :validate_by_openapi_schema!

        def show
          render json: { bad: "data" }, status: :ok, location: "http://example.com/items/1"
        end
      end
    end

    before do
      allow(resolver).to receive(:resolve).and_return(schema.except("parameters"))
      rails_controller_class._openapi_schema_resolver = resolver
    end

    def get_show
      env = Rack::MockRequest.env_for("/items/1")
      status, headers, body = rails_controller_class.action(:show).call(env)
      content = +""
      body.each { |part| content << part }
      [status, headers, content]
    end

    it "lets the handler render" do
      rails_controller_class.rescue_from(ActionController::OpenApi::ResponseValidationError) do |e|
        render json: { errors: e.validation_errors.map { |error| error["error"] } }, status: :bad_gateway
      end

      status, headers, body = get_show

      expect(status).to eq 502
      expect(JSON.parse(body)["errors"].join).to include("id")
      expect(headers.keys.map(&:downcase)).not_to include("location")
    end

    it "does not keep the Content-Type or status of the discarded response" do
      rails_controller_class.rescue_from(ActionController::OpenApi::ResponseValidationError) do |e|
        render plain: e.message
      end

      status, headers, body = get_show

      expect(status).to eq 500
      expect(headers.find { |k, _| k.casecmp?("content-type") }.last).to start_with("text/plain")
      expect(body).to start_with("Response validation failed")
    end

    it "sends an empty 500 when the handler does not render" do
      rails_controller_class.rescue_from(ActionController::OpenApi::ResponseValidationError) { |_e| nil }

      status, _headers, body = get_show

      expect(status).to eq 500
      expect(body).to eq ""
    end
  end

  describe "validating a respond_to action in a real controller" do
    let(:rails_controller_class) do
      Class.new(ActionController::Base) do
        include ActionController::OpenApi::ControllerMethods

        def self.name
          "ItemsController"
        end

        around_action :validate_by_openapi_schema!

        def show
          respond_to do |format|
            format.html { render html: "<p>Item</p>".html_safe }
            format.json { render json: { bad: "data" } }
          end
        end

        def redirect
          redirect_to "http://example.com/items"
        end

        def html_only
          render html: "<p>Item</p>".html_safe
        end
      end
    end

    before do
      allow(resolver).to receive(:resolve).and_return(schema.except("parameters"))
      rails_controller_class._openapi_schema_resolver = resolver
    end

    def get(action, accept:)
      env = Rack::MockRequest.env_for("/items/1", "HTTP_ACCEPT" => accept)
      rails_controller_class.action(action).call(env)
    end

    it "leaves the HTML page alone" do
      ["text/html", "text/html,application/xhtml+xml,*/*;q=0.8"].each do |accept|
        status, = get(:show, accept: accept)
        expect(status).to eq 200
      end
    end

    it "lets a page redirect without declaring the status, but not a JSON request" do
      ["text/html", "text/html,application/xhtml+xml,*/*;q=0.8"].each do |accept|
        status, = get(:redirect, accept: accept)
        expect(status).to eq 302
      end

      ["application/json", "*/*"].each do |accept|
        expect { get(:redirect, accept: accept) }
          .to raise_error(ActionController::OpenApi::ResponseValidationError, /status 302/)
      end
    end

    it "validates the JSON" do
      expect { get(:show, accept: "application/json") }
        .to raise_error(ActionController::OpenApi::ResponseValidationError, /id/)
    end

    it "raises when the client did not ask for the HTML it got" do
      ["application/json", "*/*"].each do |accept|
        expect { get(:html_only, accept: accept) }
          .to raise_error(ActionController::OpenApi::ResponseValidationError, %r{text/html})
      end
    end
  end
end
