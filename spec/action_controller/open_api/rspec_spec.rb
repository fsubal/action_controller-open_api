require "spec_helper"
require "tmpdir"
require "open3"
require "rbconfig"
require "action_controller/open_api/rspec"

RSpec.describe "conform_to_openapi_schema" do
  let(:schema) do
    {
      "responses" => {
        "200" => {
          "content" => {
            "application/json" => {
              "schema" => {
                "type" => "object",
                "required" => ["id"],
                "properties" => { "id" => { "type" => "integer" } }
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

  def create_schema
    path = @tmpdir.join("items")
    path.mkpath
    path.join("_show.schema.json").write(JSON.generate(schema))
  end

  def mock_response(body)
    controller_class = double("controller_class", view_paths: [double("view_path", to_path: @tmpdir.to_s)])
    request = double("request",
      path_parameters: { controller: "items", action: "show" },
      controller_class: controller_class
    )
    double("response", status: 200, body: body, media_type: "application/json", request: request)
  end

  it "matches a response that conforms to the schema" do
    create_schema

    expect(mock_response('{"id": 1}')).to conform_to_openapi_schema
  end

  it "does not match a response that violates the schema, and says why" do
    create_schema
    matcher = conform_to_openapi_schema

    expect(matcher.matches?(mock_response('{"id": "one"}'))).to be(false)
    expect(matcher.failure_message).to include("Response does not conform to OpenAPI schema for items#show")
    expect(matcher.failure_message).to include("is not an integer")
  end

  it "does not match when no schema file exists, and says where it is expected" do
    matcher = conform_to_openapi_schema

    expect(matcher.matches?(mock_response('{"id": 1}'))).to be(false)
    expect(matcher.failure_message).to include("No OpenAPI schema found for items#show")
  end

  it "reports a mismatch as a failed match when Minitest is loaded" do
    create_schema
    stub_const("Minitest::Assertion", Class.new(Exception)) # rubocop:disable Lint/InheritException

    expect(mock_response('{"id": "one"}')).not_to conform_to_openapi_schema
  end

  it "does not hide errors other than a mismatch" do
    expect { conform_to_openapi_schema.matches?(Object.new) }.to raise_error(NoMethodError)
  end

  it "loads the assertion method by itself" do
    # In a separate process, since other specs load action_controller/open_api/test_helper
    script = <<~RUBY
      require "rspec"
      require "action_controller/open_api/rspec"
      print ActionController::OpenApi::TestHelper.instance_methods.inspect
    RUBY
    output, status = Open3.capture2e(RbConfig.ruby, "-I", File.expand_path("../../../lib", __dir__), "-e", script)

    expect(status).to be_success, output
    expect(output).to include("assert_response_conforms_to_openapi_schema")
  end
end
