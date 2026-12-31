require "spec_helper"
require "tmpdir"
require "action_dispatch"

RSpec.describe ActionController::OpenApi::ResponseValidator do
  let(:validator) { described_class.new }

  def mock_response(status:, body:, media_type: "application/json")
    double("response", status: status, body: body, media_type: media_type)
  end

  describe "the entries of validation_errors" do
    it "say where in the body the problem is, or what is wrong with the whole response" do
      content = { "application/json" => { "schema" => { "properties" => { "id" => { "type" => "integer" } } } } }
      schema = { "responses" => { "200" => { "content" => content } } }

      { [200, '{"id": "x"}'] => ["/id", "type"], [200, "{"] => ["", "invalid_json"], [404, "{}"] => ["", "undeclared_status"] }.each do |(status, body), expected|
        expect { described_class.new(schema).validate!(mock_response(status: status, body: body)) }
          .to raise_error(ActionController::OpenApi::ResponseValidationError) { |e| expect(e.validation_errors.map { |error| error.values_at("pointer", "type") }).to eq [expected] }
      end
    end
  end

  describe "#validate!" do
    it "passes when response matches exact status schema" do
      schema = {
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
      response = mock_response(status: 200, body: '{"id": 1}')

      expect { described_class.new(schema).validate!(response) }.not_to raise_error
    end

    it "raises when response doesn't match schema" do
      schema = {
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
      response = mock_response(status: 200, body: '{"name": "test"}')

      expect { described_class.new(schema).validate!(response) }.to raise_error(
        ActionController::OpenApi::ResponseValidationError
      )
    end

    it "keeps the rejected values and the schema out of validation_errors" do
      schema = {
        "responses" => {
          "200" => {
            "content" => {
              "application/json" => { "schema" => { "type" => "object", "required" => ["email"] } }
            }
          }
        }
      }
      response = mock_response(status: 200, body: '{"password": "hunter2"}')

      expect { described_class.new(schema).validate!(response) }.to raise_error(
        ActionController::OpenApi::ResponseValidationError
      ) do |error|
        json = JSON.generate(error.validation_errors)
        expect(json).to include("missing required properties: email")
        expect(json).not_to include("hunter2")
        expect(json).not_to include("root_schema")
        expect(error.unsafe_details.first["data"]).to eq("password" => "hunter2")
      end
    end

    it "falls back to wildcard status (2XX)" do
      schema = {
        "responses" => {
          "2XX" => {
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
      response = mock_response(status: 201, body: '{"id": 1}')

      expect { described_class.new(schema).validate!(response) }.not_to raise_error
    end

    it "falls back to default response schema" do
      schema = {
        "responses" => {
          "default" => {
            "content" => {
              "application/json" => {
                "schema" => {
                  "type" => "object",
                  "properties" => { "error" => { "type" => "string" } }
                }
              }
            }
          }
        }
      }
      response = mock_response(status: 500, body: '{"error": "internal"}')

      expect { described_class.new(schema).validate!(response) }.not_to raise_error
    end

    it "raises on invalid JSON response body" do
      schema = {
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
      response = mock_response(status: 200, body: "not json")

      expect { described_class.new(schema).validate!(response) }.to raise_error(
        ActionController::OpenApi::ResponseValidationError
      ) do |error|
        expect(error.validation_errors.first["error"]).to include("Invalid JSON")
      end
    end

    it "skips validation when no responses key in schema" do
      schema = { "summary" => "test" }
      response = mock_response(status: 200, body: "anything")

      expect { described_class.new(schema).validate!(response) }.not_to raise_error
    end

    describe "a status that the schema does not declare" do
      def validate(status, responses: { "200" => {}, "4XX" => {} }, **options)
        response = mock_response(status: status, body: "", **options.slice(:media_type))
        described_class.new("responses" => responses).validate!(response, **options.slice(:requested_formats))
      end

      it "raises, naming it and those declared" do
        expect { validate(500) }
          .to raise_error(ActionController::OpenApi::ResponseValidationError, /status 500.*declared: 200, 4XX/)
      end

      it "raises when no status is declared" do
        expect { validate(200, responses: {}) }
          .to raise_error(ActionController::OpenApi::ResponseValidationError, /declared: none/)
      end

      it "passes for a class, a default and a status without a value" do
        expect { validate(404) }.not_to raise_error
        expect { validate(500, responses: { "default" => {} }) }.not_to raise_error
        expect { validate(204, responses: { "204" => nil }) }.not_to raise_error
      end

      it "passes for 304, which a conditional GET answers in place of 200" do
        expect { validate(304) }.not_to raise_error
      end

      it "passes for a non-JSON response that the client requested, such as a page's redirect" do
        expect { validate(302, media_type: "text/html", requested_formats: ["text/html"]) }.not_to raise_error
        expect { validate(302, media_type: "text/html", requested_formats: ["application/json"]) }
          .to raise_error(ActionController::OpenApi::ResponseValidationError, /302/)
      end
    end

    it "skips validation for non-JSON content types" do
      schema = {
        "responses" => {
          "200" => {
            "content" => {
              "text/html" => {
                "schema" => { "type" => "string" }
              }
            }
          }
        }
      }
      response = mock_response(status: 200, body: "<html></html>", media_type: "text/html")

      expect { described_class.new(schema).validate!(response) }.not_to raise_error
    end
  end

  describe "media types" do
    def schema_declaring(*others)
      json = { "application/json" => { "schema" => { "type" => "object", "required" => ["id"] } } }
      { "responses" => { "200" => { "content" => others.to_h { |type| [type, {}] }.merge(json) } } }
    end

    def validate(schema, media_type:, body: "<html></html>", requested: [])
      response = mock_response(status: 200, body: body, media_type: media_type)
      described_class.new(schema).validate!(response, requested_formats: requested.map { |type| Mime::Type.lookup(type) })
    end

    it "skips a non-JSON response that the schema declares" do
      ["text/html", "Text/HTML; charset=utf-8", "text/*", "*/*"].each do |declared|
        expect { validate(schema_declaring(declared), media_type: "text/html") }.not_to raise_error
      end
    end

    it "still validates a JSON response when other media types are declared" do
      expect { validate(schema_declaring("text/html", "*/*"), media_type: "application/json", body: "{}") }
        .to raise_error(ActionController::OpenApi::ResponseValidationError)
    end

    it "raises on an undeclared non-JSON response, naming its media type" do
      expect { validate(schema_declaring, media_type: "text/html") }
        .to raise_error(ActionController::OpenApi::ResponseValidationError, %r{Invalid JSON.*text/html})
    end

    it "skips an undeclared non-JSON response that the client requested" do
      expect { validate(schema_declaring, media_type: "text/html", requested: ["text/html"]) }.not_to raise_error
    end

    it "raises when the client requested another media type, or any" do
      ["application/json", "*/*"].each do |requested|
        expect { validate(schema_declaring, media_type: "text/html", requested: [requested]) }
          .to raise_error(ActionController::OpenApi::ResponseValidationError)
      end
    end

    it "validates JSON whatever the client requested" do
      expect { validate(schema_declaring, media_type: "application/json", body: "{}", requested: ["text/html"]) }
        .to raise_error(ActionController::OpenApi::ResponseValidationError)
    end

    it "validates JSON declared with a suffix or a charset" do
      { "application/problem+json" => "application/problem+json", "application/json; charset=utf-8" => "application/json" }.each do |declared, sent|
        schema = { "responses" => { "200" => { "content" => { declared => { "schema" => { "required" => ["title"] } } } } } }

        expect { validate(schema, media_type: sent, body: '{"title": "a"}') }.not_to raise_error
        expect { validate(schema, media_type: sent, body: "{}") }
          .to raise_error(ActionController::OpenApi::ResponseValidationError, /title/)
      end
    end

    it "validates undeclared +json responses against the application/json schema" do
      type = "application/vnd.api+json"

      expect { validate(schema_declaring, media_type: type, body: "{}", requested: [type]) }
        .to raise_error(ActionController::OpenApi::ResponseValidationError)
      expect { validate(schema_declaring(type), media_type: type, body: "{}") }.not_to raise_error
    end
  end

  describe "$defs / $ref resolution" do
    let(:item_def) do
      {
        "type" => "object",
        "required" => ["id", "name"],
        "properties" => {
          "id" => { "type" => "integer" },
          "name" => { "type" => "string" }
        }
      }
    end

    it "resolves $ref in response body schema" do
      schema = {
        "$defs" => { "Item" => item_def },
        "responses" => {
          "200" => {
            "content" => {
              "application/json" => {
                "schema" => { "$ref" => "#/$defs/Item" }
              }
            }
          }
        }
      }
      response = mock_response(status: 200, body: '{"id": 1, "name": "widget"}')

      expect { described_class.new(schema).validate!(response) }.not_to raise_error
    end

    it "raises when data is invalid against referenced type" do
      schema = {
        "$defs" => { "Item" => item_def },
        "responses" => {
          "200" => {
            "content" => {
              "application/json" => {
                "schema" => { "$ref" => "#/$defs/Item" }
              }
            }
          }
        }
      }
      response = mock_response(status: 200, body: '{"id": "not-an-integer", "name": "widget"}')

      expect { described_class.new(schema).validate!(response) }.to raise_error(
        ActionController::OpenApi::ResponseValidationError
      )
    end

    it "validates against a YAML schema whose status is unquoted" do
      schema = Dir.mktmpdir do |dir|
        path = Pathname(dir).join("show.schema.yaml")
        path.write(<<~YAML)
          responses:
            200:
              content:
                application/json:
                  schema: { type: object, required: [id] }
        YAML
        ActionController::OpenApi::SchemaFile.parse(path)
      end

      expect { described_class.new(schema).validate!(mock_response(status: 200, body: "{}")) }
        .to raise_error(ActionController::OpenApi::ResponseValidationError)
    end

    it "does not break schemas without $defs" do
      schema = {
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
      response = mock_response(status: 200, body: '{"id": 1}')

      expect { described_class.new(schema).validate!(response) }.not_to raise_error
    end
  end

  describe "OpenAPI 3.1 schemas" do
    def expect_validation(property, value)
      schema = { "responses" => { "200" => { "content" => { "application/json" => { "schema" => { "properties" => { "a" => property } } } } } } }
      response = mock_response(status: 200, body: JSON.generate("a" => value))

      expect { described_class.new(schema).validate!(response) }
    end

    it "accepts null for a type that includes it" do
      expect_validation({ "type" => ["string", "null"] }, nil).not_to raise_error
    end

    it "matches a pattern against the whole string, not against one of its lines" do
      expect_validation({ "pattern" => "^[a-z]+$" }, "abc").not_to raise_error
      ["abc\n<script>", "<script>\nabc", "abc\n"].each do |value|
        expect_validation({ "pattern" => "^[a-z]+$" }, value).to raise_error(ActionController::OpenApi::ResponseValidationError)
      end
    end

    it "reads exclusiveMinimum as a number" do
      expect_validation({ "exclusiveMinimum" => 0 }, 1).not_to raise_error
      expect_validation({ "exclusiveMinimum" => 0 }, 0).to raise_error(ActionController::OpenApi::ResponseValidationError)
    end

    it "keeps to the dialect when the application configures another" do
      allow(JSONSchemer.configuration).to receive(:meta_schema).and_return(JSONSchemer.openapi30)

      expect_validation({ "type" => ["string", "null"] }, nil).not_to raise_error
      expect_validation({ "type" => "string", "nullable" => true }, nil)
        .to raise_error(ActionController::OpenApi::ResponseValidationError)
    end
  end
end
