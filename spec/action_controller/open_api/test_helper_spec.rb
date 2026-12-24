require "spec_helper"
require "tmpdir"
require "action_controller/open_api/test_helper"

RSpec.describe ActionController::OpenApi::TestHelper do
  let(:helper) do
    Object.new.tap { |o| o.extend(described_class) }
  end

  let(:schema) do
    {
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

  around do |example|
    Dir.mktmpdir do |dir|
      @tmpdir = Pathname(dir)
      example.run
    end
  end

  def create_schema(controller_path, action_name, content)
    path = @tmpdir.join(controller_path)
    path.mkpath
    file = path.join("#{action_name}.schema.json")
    file.write(JSON.generate(content))
  end

  def mock_response(status:, body:, controller_path:, action_name:, media_type: "application/json")
    request = double("request",
      path_parameters: { controller: controller_path, action: action_name }
    )
    controller_class = double("controller_class")
    allow(controller_class).to receive(:respond_to?).with(:view_paths).and_return(true)
    allow(controller_class).to receive(:view_paths).and_return(
      [double("view_path", to_path: @tmpdir.to_s)]
    )
    allow(request).to receive(:controller_class).and_return(controller_class)
    double("response", status: status, body: body, media_type: media_type, request: request)
  end

  def set_response(resp)
    helper.define_singleton_method(:response) { resp }
  end

  describe "#assert_response_conforms_to_openapi_schema" do
    it "passes when response conforms to schema" do
      create_schema("items", "show", schema)
      resp = mock_response(status: 200, body: '{"id": 1, "name": "Test"}', controller_path: "items", action_name: "show")
      set_response(resp)

      expect { helper.assert_response_conforms_to_openapi_schema }.not_to raise_error
    end

    it "raises when response violates schema" do
      create_schema("items", "show", schema)
      resp = mock_response(status: 200, body: '{"id": "not_an_integer"}', controller_path: "items", action_name: "show")
      set_response(resp)

      expect { helper.assert_response_conforms_to_openapi_schema }.to raise_error(RuntimeError) do |error|
        expect(error.message).to include("items#show")
        expect(error.message).to include("Response does not conform to OpenAPI schema")
      end
    end

    it "raises with helpful message when no schema file exists" do
      resp = mock_response(status: 200, body: '{"id": 1}', controller_path: "items", action_name: "show")
      set_response(resp)

      expect { helper.assert_response_conforms_to_openapi_schema }.to raise_error(RuntimeError) do |error|
        expect(error.message).to include("No OpenAPI schema found for items#show")
        expect(error.message).to include("app/views/items/show.schema.{json,jsonc,yaml,yml}")
      end
    end

    it "raises when path_parameters are missing" do
      request = double("request", path_parameters: {})
      controller_class = double("controller_class")
      allow(request).to receive(:controller_class).and_return(controller_class)
      resp = double("response", status: 200, body: "{}", request: request)
      set_response(resp)

      expect { helper.assert_response_conforms_to_openapi_schema }.to raise_error(RuntimeError) do |error|
        expect(error.message).to include("Could not determine controller/action")
      end
    end

    it "raises on invalid JSON body" do
      schema_with_json = {
        "responses" => {
          "200" => {
            "content" => {
              "application/json" => {
                "schema" => { "type" => "object" }
              }
            }
          }
        }
      }
      create_schema("items", "show", schema_with_json)
      resp = mock_response(status: 200, body: "not valid json", controller_path: "items", action_name: "show")
      set_response(resp)

      expect { helper.assert_response_conforms_to_openapi_schema }.to raise_error(RuntimeError) do |error|
        expect(error.message).to include("Invalid JSON")
      end
    end

    it "raises on an HTML response unless the schema declares it" do
      response_to = lambda do |action_name|
        mock_response(status: 200, body: "<html></html>", media_type: "text/html", controller_path: "items", action_name: action_name)
      end
      create_schema("items", "show", schema)
      set_response(response_to.call("show"))
      expect { helper.assert_response_conforms_to_openapi_schema }.to raise_error(RuntimeError, %r{text/html})

      schema["responses"]["200"]["content"]["text/html"] = {}
      create_schema("items", "index", schema)
      set_response(response_to.call("index"))
      expect { helper.assert_response_conforms_to_openapi_schema }.not_to raise_error
    end

    it "raises on a status that the schema does not declare" do
      create_schema("items", "show", { "responses" => { "200" => {} } })
      resp = mock_response(status: 500, body: "{}", controller_path: "items", action_name: "show")
      set_response(resp)

      expect { helper.assert_response_conforms_to_openapi_schema }.to raise_error(/status 500, which the schema does not declare/)
    end

    it "passes when schema has no responses key" do
      create_schema("items", "show", { "summary" => "Get an item" })
      resp = mock_response(status: 200, body: "anything", controller_path: "items", action_name: "show")
      set_response(resp)

      expect { helper.assert_response_conforms_to_openapi_schema }.not_to raise_error
    end
  end
end
