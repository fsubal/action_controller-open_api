require "spec_helper"
require "stringio"

RSpec.describe ActionController::OpenApi::RequestValidator do
  def mock_request(query: {}, path: {}, headers: {}, body: nil, form: nil)
    req = double("request")
    allow(req).to receive(:query_parameters).and_return(query)
    allow(req).to receive(:path_parameters).and_return(path)
    allow(req).to receive(:headers).and_return(headers)
    allow(req).to receive(:cookie_jar).and_return({})
    allow(req).to receive(:media_type).and_return(form ? "multipart/form-data" : "application/json")
    if body
      string_io = StringIO.new(body)
      allow(req).to receive(:body).and_return(string_io)
    end
    allow(req).to receive(:content_length).and_return(nil)
    allow(req).to receive(:request_parameters).and_return(form || {})
    req
  end

  describe "parameter validation" do
    it "passes when required parameter is present and valid" do
      schema = {
        "parameters" => [
          { "name" => "id", "in" => "query", "required" => true, "schema" => { "type" => "integer" } }
        ]
      }
      request = mock_request(query: { "id" => "42" })

      expect { described_class.new(schema).validate!(request) }.not_to raise_error
    end

    it "raises when required parameter is missing" do
      schema = {
        "parameters" => [
          { "name" => "id", "in" => "query", "required" => true, "schema" => { "type" => "integer" } }
        ]
      }
      request = mock_request(query: {})

      expect { described_class.new(schema).validate!(request) }.to raise_error(
        ActionController::OpenApi::RequestValidationError
      ) do |error|
        expect(error.validation_errors.first["error"]).to include("Missing required")
      end
    end

    it "skips validation for optional missing parameters" do
      schema = {
        "parameters" => [
          { "name" => "page", "in" => "query", "required" => false, "schema" => { "type" => "integer" } }
        ]
      }
      request = mock_request(query: {})

      expect { described_class.new(schema).validate!(request) }.not_to raise_error
    end

    it "validates path parameters" do
      schema = {
        "parameters" => [
          { "name" => "id", "in" => "path", "required" => true, "schema" => { "type" => "integer" } }
        ]
      }
      request = mock_request(path: { id: "42" })

      expect { described_class.new(schema).validate!(request) }.not_to raise_error
    end

    it "raises when parameter value doesn't match schema type" do
      schema = {
        "parameters" => [
          { "name" => "id", "in" => "query", "required" => true, "schema" => { "type" => "integer" } }
        ]
      }
      request = mock_request(query: { "id" => "not_a_number" })

      expect { described_class.new(schema).validate!(request) }.to raise_error(
        ActionController::OpenApi::RequestValidationError
      )
    end

    it "coerces boolean string values" do
      schema = {
        "parameters" => [
          { "name" => "active", "in" => "query", "required" => true, "schema" => { "type" => "boolean" } }
        ]
      }
      request = mock_request(query: { "active" => "true" })

      expect { described_class.new(schema).validate!(request) }.not_to raise_error
    end

    it "validates header parameters" do
      schema = {
        "parameters" => [
          { "name" => "X-Api-Key", "in" => "header", "required" => true, "schema" => { "type" => "string" } }
        ]
      }
      request = mock_request(headers: { "X-Api-Key" => "secret" })

      expect { described_class.new(schema).validate!(request) }.not_to raise_error
    end
  end

  describe "request body validation" do
    it "keeps the rejected values and the schema out of validation_errors" do
      schema = {
        "requestBody" => {
          "content" => {
            "application/json" => { "schema" => { "type" => "object", "required" => ["email"] } }
          }
        }
      }
      request = mock_request(body: '{"password": "hunter2"}')

      expect { described_class.new(schema).validate!(request) }.to raise_error(
        ActionController::OpenApi::RequestValidationError
      ) do |error|
        json = JSON.generate(error.validation_errors)
        expect(json).to include("missing required properties: email")
        expect(json).not_to include("hunter2")
        expect(json).not_to include("root_schema")
        expect(error.unsafe_details.first["data"]).to eq("password" => "hunter2")
      end
    end

    describe "a request without a body" do
      def validate(required:, **request)
        body = { "content" => { "application/json" => { "schema" => { "type" => "object", "required" => ["name"] } } } }
        body["required"] = required unless required.nil?
        req = mock_request(body: "")
        request.each { |name, value| allow(req).to receive(name).and_return(value) }
        described_class.new({ "requestBody" => body }).validate!(req)
      end

      it "raises if the body is required" do
        [{}, { body: nil }, { media_type: nil }, { media_type: "multipart/form-data" }].each do |request|
          expect { validate(required: true, **request) }
            .to raise_error(ActionController::OpenApi::RequestValidationError, /Missing required request body/)
        end
      end

      it "passes if it is not, which is the default" do
        [false, nil].each do |required|
          expect { validate(required: required) }.not_to raise_error
          expect { validate(required: required, body: nil) }.not_to raise_error
        end
      end

      it "takes a form without fields for a body" do
        form = { media_type: "multipart/form-data", content_length: "20" }
        content = { "multipart/form-data" => { "schema" => { "type" => "object" } } }
        req = mock_request(form: {})
        allow(req).to receive(:content_length).and_return("20")

        expect { described_class.new({ "requestBody" => { "required" => true, "content" => content } }).validate!(req) }.not_to raise_error
        content["multipart/form-data"]["schema"]["required"] = ["name"]
        expect { described_class.new({ "requestBody" => { "content" => content } }).validate!(req) }
          .to raise_error(ActionController::OpenApi::RequestValidationError, /name/)
        expect { validate(required: false, **form) }.to raise_error(ActionController::OpenApi::RequestValidationError, /not declare/)
      end

      it "still validates an empty object" do
        expect { validate(required: false, body: StringIO.new("{}")) }
          .to raise_error(ActionController::OpenApi::RequestValidationError, /name/)
      end
    end

    it "passes when body matches schema" do
      schema = {
        "requestBody" => {
          "content" => {
            "application/json" => {
              "schema" => {
                "type" => "object",
                "required" => ["name"],
                "properties" => {
                  "name" => { "type" => "string" }
                }
              }
            }
          }
        }
      }
      request = mock_request(body: '{"name": "test"}')

      expect { described_class.new(schema).validate!(request) }.not_to raise_error
    end

    it "raises when body doesn't match schema" do
      schema = {
        "requestBody" => {
          "content" => {
            "application/json" => {
              "schema" => {
                "type" => "object",
                "required" => ["name"],
                "properties" => {
                  "name" => { "type" => "string" }
                }
              }
            }
          }
        }
      }
      request = mock_request(body: '{"age": 25}')

      expect { described_class.new(schema).validate!(request) }.to raise_error(
        ActionController::OpenApi::RequestValidationError
      )
    end

    it "raises when body contains invalid JSON" do
      schema = {
        "requestBody" => {
          "content" => {
            "application/json" => {
              "schema" => { "type" => "object" }
            }
          }
        }
      }
      request = mock_request(body: "not json")

      expect { described_class.new(schema).validate!(request) }.to raise_error(
        ActionController::OpenApi::RequestValidationError
      ) do |error|
        expect(error.validation_errors.first["error"]).to include("Invalid JSON")
      end
    end

    it "rewinds request body after reading" do
      schema = {
        "requestBody" => {
          "content" => {
            "application/json" => {
              "schema" => { "type" => "object" }
            }
          }
        }
      }
      body_io = StringIO.new('{"name": "test"}')
      request = double("request",
        query_parameters: {}, path_parameters: {},
        headers: {}, cookie_jar: {}, body: body_io, media_type: "application/json"
      )

      described_class.new(schema).validate!(request)

      expect(body_io.read).to eq '{"name": "test"}'
    end
  end

  describe "multipart/form-data request body validation" do
    let(:form_schema) do
      {
        "requestBody" => {
          "required" => true,
          "content" => {
            "multipart/form-data" => {
              "schema" => {
                "type" => "object",
                "required" => ["title"],
                "properties" => {
                  "title" => { "type" => "string" }
                }
              }
            }
          }
        }
      }
    end

    it "passes when all required form fields are present" do
      request = mock_request(form: { "title" => "hello" })
      expect { described_class.new(form_schema).validate!(request) }.not_to raise_error
    end

    it "raises when a required text field is missing" do
      request = mock_request(form: {})
      expect { described_class.new(form_schema).validate!(request) }.to raise_error(
        ActionController::OpenApi::RequestValidationError
      )
    end

    it "passes when a required file field (format: binary) is present" do
      schema = {
        "requestBody" => {
          "required" => true,
          "content" => {
            "multipart/form-data" => {
              "schema" => {
                "type" => "object",
                "required" => ["attachment"],
                "properties" => {
                  "attachment" => { "type" => "string", "format" => "binary" }
                }
              }
            }
          }
        }
      }
      uploaded_file = double("uploaded_file", original_filename: "file.pdf")
      request = mock_request(form: { "attachment" => uploaded_file })
      expect { described_class.new(schema).validate!(request) }.not_to raise_error
    end

    it "raises when a required file field is missing" do
      schema = {
        "requestBody" => {
          "required" => true,
          "content" => {
            "multipart/form-data" => {
              "schema" => {
                "type" => "object",
                "required" => ["attachment"],
                "properties" => {
                  "attachment" => { "type" => "string", "format" => "binary" }
                }
              }
            }
          }
        }
      }
      request = mock_request(form: {})
      expect { described_class.new(schema).validate!(request) }.to raise_error(
        ActionController::OpenApi::RequestValidationError
      )
    end

    it "passes when schema has only application/json content (existing behaviour unaffected)" do
      schema = {
        "requestBody" => {
          "content" => {
            "application/json" => {
              "schema" => {
                "type" => "object",
                "required" => ["name"],
                "properties" => {
                  "name" => { "type" => "string" }
                }
              }
            }
          }
        }
      }
      request = mock_request(body: '{"name": "test"}')
      expect { described_class.new(schema).validate!(request) }.not_to raise_error
    end
  end

  describe "values of a URL or a form" do
    def validate_query(value, schema, defs: {})
      parameter = { "name" => "q", "in" => "query", "schema" => schema }
      described_class.new({ "$defs" => defs, "parameters" => [parameter] }).validate!(mock_request(query: { "q" => value }))
    end

    let(:object) { { "type" => "object", "properties" => { "age" => { "type" => "integer" } } } }

    it "are converted to nullable, array and object types" do
      expect { validate_query("1", { "type" => ["integer", "null"] }) }.not_to raise_error
      expect { validate_query(["1", "2"], { "type" => "array", "items" => { "type" => "integer" } }) }.not_to raise_error
      expect { validate_query({ "age" => "1" }, object) }.not_to raise_error
    end

    it "are converted through $ref and compositions" do
      expect { validate_query({ "age" => "1" }, { "allOf" => [{ "$ref" => "#/$defs/A" }] }, defs: { "A" => { "$ref" => "#/$defs/B" }, "B" => object }) }
        .not_to raise_error
    end

    it "are converted where another constraint excludes the string that an alternative allows" do
      either = { "anyOf" => [{ "type" => "integer" }, { "type" => "string" }] }

      expect { validate_query("42", either.merge("type" => "integer")) }.not_to raise_error
      expect { validate_query("42", { "allOf" => [either, { "type" => "number" }] }) }.not_to raise_error
      expect { validate_query({ "a" => "42" }, { "allOf" => [{ "properties" => { "a" => either } }, { "properties" => { "a" => { "type" => "integer" } } }] }) }
        .not_to raise_error
      expect { validate_query("42", either.merge("maxLength" => 1)) }.to raise_error(ActionController::OpenApi::RequestValidationError)
    end

    it "are converted unless an alternative allows the string itself" do
      [{ "const" => "007" }, { "enum" => ["007", "x"] }].each do |literal|
        schema = { "oneOf" => [{ "type" => "integer", "minimum" => 10 }, literal] }

        expect { validate_query("007", schema) }.not_to raise_error
        expect { validate_query("12", schema) }.not_to raise_error
        expect { validate_query("5", schema) }.to raise_error(ActionController::OpenApi::RequestValidationError)
      end
      expect { validate_query("007", { "anyOf" => [{ "type" => "integer", "minimum" => 10 }, { "minLength" => 3 }] }) }.not_to raise_error
    end

    it "are converted by a definition with a percent-encoded name" do
      schema = { "$ref" => "#/$defs/My%20Id", "$defs" => { "My Id" => { "type" => "integer" } } }

      expect { validate_query("5", schema) }.not_to raise_error
      expect { validate_query("x", schema) }.to raise_error(ActionController::OpenApi::RequestValidationError)
    end

    it "are converted to the types of const and enum" do
      expect { validate_query("2", { "enum" => [1, 2] }) }.not_to raise_error
      expect { validate_query("true", { "const" => true }) }.not_to raise_error
      expect { validate_query("5.0", { "type" => "number", "enum" => [5] }) }.not_to raise_error
      expect { validate_query("3", { "enum" => [1, 2] }) }.to raise_error(ActionController::OpenApi::RequestValidationError)
    end

    it "are converted by the alternative that names the property" do
      schema = { "oneOf" => [{ "required" => ["n"], "properties" => { "n" => { "type" => "integer" } } }, { "required" => ["m"] }] }

      expect { validate_query({ "n" => "5" }, schema) }.not_to raise_error
    end

    it "are refused where they are not of the type" do
      ["x", "0x1A", "1_000", ""].each do |value|
        expect { validate_query(value, { "type" => "integer" }) }.to raise_error(ActionController::OpenApi::RequestValidationError)
      end
      expect { validate_query(["1", "x"], { "type" => "array", "items" => { "type" => "integer" } }) }
        .to raise_error(ActionController::OpenApi::RequestValidationError)
    end

    it "stay strings where a string is allowed" do
      expect { validate_query("1", { "type" => ["integer", "string"], "maxLength" => 1, "not" => { "type" => "integer" } }) }.not_to raise_error
    end

    it "are converted in a form, with files as strings" do
      file = double("uploaded_file", original_filename: "a.png")
      properties = {
        "age" => { "type" => "integer" }, "price" => { "type" => "number" }, "active" => { "type" => "boolean" },
        "files" => { "type" => "array", "items" => { "type" => "string", "format" => "binary" } }
      }
      schema = { "requestBody" => { "content" => { "multipart/form-data" => { "schema" => { "type" => "object", "properties" => properties } } } } }
      validate = ->(form) { described_class.new(schema).validate!(mock_request(form: form)) }

      expect { validate.call("age" => "5", "price" => "1.5", "active" => "false", "files" => [file]) }.not_to raise_error
      expect { validate.call("active" => "maybe") }.to raise_error(ActionController::OpenApi::RequestValidationError, /active/)
    end
  end

  describe "request media types" do
    let(:json_content) do
      { "application/json" => { "schema" => { "type" => "object", "required" => ["name"] } } }
    end
    let(:urlencoded) { "application/x-www-form-urlencoded" }

    def validate(content, media_type:, **request)
      req = mock_request(**request)
      allow(req).to receive(:media_type).and_return(media_type)
      described_class.new({ "requestBody" => { "content" => content } }).validate!(req)
    end

    it "raises on an undeclared media type, naming it, also if the body is valid JSON" do
      form_content = { urlencoded => { "schema" => { "type" => "object" } } }

      [json_content, form_content].each do |content|
        expect { validate(content, body: '{"name": "test"}', media_type: "text/plain") }
          .to raise_error(ActionController::OpenApi::RequestValidationError, %r{text/plain.*not declare})
        expect { validate(content, body: '{"name": "test"}', media_type: nil) }
          .to raise_error(ActionController::OpenApi::RequestValidationError, /no Content-Type/)
      end
    end

    it "validates undeclared JSON against the schema of a form" do
      content = { urlencoded => { "schema" => { "type" => "object", "required" => ["name"] } } }

      expect { validate(content, body: '{"name": "test"}', media_type: "application/json") }.not_to raise_error
      ["{}", "[]", "{"].each do |body|
        expect { validate(content, body: body, media_type: "application/json") }
          .to raise_error(ActionController::OpenApi::RequestValidationError)
      end
    end

    it "raises on an undeclared form whose body Rails has already read" do
      content = { "application/json" => { "schema" => { "type" => "object" } } }

      [urlencoded, "multipart/form-data"].each do |media_type|
        expect { validate(content, body: "", form: { "name" => "test" }, media_type: media_type) }
          .to raise_error(ActionController::OpenApi::RequestValidationError, /#{media_type}.*not declare/)
        expect { validate(content, body: "", media_type: media_type) }.not_to raise_error
      end
    end

    it "does not parse a declared non-JSON body as JSON" do
      expect { validate(json_content.merge(urlencoded => {}), body: "name=test", media_type: urlencoded) }
        .not_to raise_error
    end

    it "validates a declared urlencoded body against its schema" do
      content = { urlencoded => { "schema" => { "type" => "object", "required" => ["age"], "properties" => { "age" => { "type" => "integer" } } } } }

      expect { validate(content, form: { "age" => "5" }, media_type: urlencoded) }.not_to raise_error
      expect { validate(content, form: { "age" => "x" }, media_type: urlencoded) }
        .to raise_error(ActionController::OpenApi::RequestValidationError, /age/)
    end

    it "validates JSON declared with a suffix or a charset" do
      { "application/vnd.api+json" => "application/vnd.api+json", "application/json; charset=utf-8" => "application/json" }.each do |declared, sent|
        expect { validate({ declared => json_content.values.first }, body: '{"a": 1}', media_type: sent) }
          .to raise_error(ActionController::OpenApi::RequestValidationError, /name/)
      end
    end

    it "validates a multipart body against its own schema when JSON is declared too" do
      form_content = { "multipart/form-data" => { "schema" => { "type" => "object", "required" => ["title"] } } }
      content = json_content.merge(form_content)

      expect { validate(content, form: { "title" => "a" }, body: "--x", media_type: "multipart/form-data") }
        .not_to raise_error
      expect { validate(content, form: { "name" => "a" }, body: "--x", media_type: "multipart/form-data") }
        .to raise_error(ActionController::OpenApi::RequestValidationError, /title/)
    end

    it "validates JSON as JSON when a form is declared too" do
      expect { validate(json_content.merge(urlencoded => {}), body: "{}", media_type: "application/json") }
        .to raise_error(ActionController::OpenApi::RequestValidationError, /name/)
    end
  end

  describe "the entries of validation_errors" do
    def entries(schema, **request)
      media_type = request.delete(:media_type)
      req = mock_request(**request)
      allow(req).to receive(:media_type).and_return(media_type) if media_type
      described_class.new(schema).validate!(req)
      []
    rescue ActionController::OpenApi::RequestValidationError => e
      e.validation_errors.map { |error| error.except("error") }
    end

    it "say where in a parameter's value the problem is" do
      schema = {
        "parameters" => [
          { "name" => "ids", "in" => "query", "schema" => { "type" => "array", "items" => { "type" => "integer" } } },
          { "name" => "page", "in" => "query", "required" => true }
        ]
      }

      expect(entries(schema, query: { "ids" => %w[1 x] })).to eq [
        { "pointer" => "/1", "type" => "type", "parameter" => "ids", "in" => "query" },
        { "pointer" => "", "type" => "required", "parameter" => "page", "in" => "query" }
      ]
    end

    it "leave the values of parameters to unsafe_details" do
      schema = { "parameters" => [{ "name" => "token", "in" => "query", "schema" => { "type" => "string", "maxLength" => 3 } }] }

      expect { described_class.new(schema).validate!(mock_request(query: { "token" => "hunter2" })) }
        .to raise_error(ActionController::OpenApi::RequestValidationError) { |e|
          expect(JSON.generate(e.validation_errors) + e.message).not_to include("hunter2")
          expect(e.unsafe_details.first["data"]).to eq "hunter2"
        }
    end

    it "say where in the body it is, or what is wrong with the whole body" do
      body = { "required" => true, "content" => { "application/json" => { "schema" => { "required" => ["name"] } } } }
      schema = { "requestBody" => body }

      expect(entries(schema, body: "{}")).to eq [{ "pointer" => "/name", "type" => "required" }]
      expect(entries(schema, body: "")).to eq [{ "pointer" => "", "type" => "required" }]
      expect(entries(schema, body: "{")).to eq [{ "pointer" => "", "type" => "invalid_json" }]
      expect(entries(schema, body: "{}", media_type: "text/plain")).to eq [{ "pointer" => "", "type" => "media_type" }]
    end
  end

  describe "no validation needed" do
    it "passes when schema has no parameters or requestBody" do
      schema = { "responses" => {} }
      request = mock_request

      expect { described_class.new(schema).validate!(request) }.not_to raise_error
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

    it "resolves $ref in requestBody schema" do
      schema = {
        "$defs" => { "Item" => item_def },
        "requestBody" => {
          "content" => {
            "application/json" => {
              "schema" => { "$ref" => "#/$defs/Item" }
            }
          }
        }
      }
      request = mock_request(body: '{"id": 1, "name": "foo"}')

      expect { described_class.new(schema).validate!(request) }.not_to raise_error
    end

    it "resolves $ref in parameter schema" do
      schema = {
        "$defs" => {
          "ItemId" => { "type" => "integer", "minimum" => 1 }
        },
        "parameters" => [
          { "name" => "id", "in" => "query", "required" => true, "schema" => { "$ref" => "#/$defs/ItemId" } }
        ]
      }
      request = mock_request(query: { "id" => "42" })

      expect { described_class.new(schema).validate!(request) }.not_to raise_error
    end

    it "raises when referenced type matches but data is invalid" do
      schema = {
        "$defs" => { "Item" => item_def },
        "requestBody" => {
          "content" => {
            "application/json" => {
              "schema" => { "$ref" => "#/$defs/Item" }
            }
          }
        }
      }
      request = mock_request(body: '{"id": "not-an-integer", "name": "foo"}')

      expect { described_class.new(schema).validate!(request) }.to raise_error(
        ActionController::OpenApi::RequestValidationError
      )
    end

    it "does not break schemas without $defs" do
      schema = {
        "requestBody" => {
          "content" => {
            "application/json" => {
              "schema" => {
                "type" => "object",
                "required" => ["name"],
                "properties" => { "name" => { "type" => "string" } }
              }
            }
          }
        }
      }
      request = mock_request(body: '{"name": "test"}')

      expect { described_class.new(schema).validate!(request) }.not_to raise_error
    end
  end

  describe "OpenAPI 3.1 schemas" do
    def expect_validation(property, value)
      schema = { "requestBody" => { "content" => { "application/json" => { "schema" => { "properties" => { "a" => property } } } } } }
      request = mock_request(body: JSON.generate("a" => value))

      expect { described_class.new(schema).validate!(request) }
    end

    it "accepts null for a type that includes it" do
      expect_validation({ "type" => ["string", "null"] }, nil).not_to raise_error
    end

    it "matches a pattern against the whole string, not against one of its lines" do
      expect_validation({ "pattern" => "^[a-z]+$" }, "abc").not_to raise_error
      ["abc\n<script>", "<script>\nabc", "abc\n"].each do |value|
        expect_validation({ "pattern" => "^[a-z]+$" }, value).to raise_error(ActionController::OpenApi::RequestValidationError)
      end
    end

    it "reads exclusiveMinimum as a number" do
      expect_validation({ "exclusiveMinimum" => 0 }, 1).not_to raise_error
      expect_validation({ "exclusiveMinimum" => 0 }, 0).to raise_error(ActionController::OpenApi::RequestValidationError)
    end

    it "keeps to the dialect when the application configures another" do
      allow(JSONSchemer.configuration).to receive(:meta_schema).and_return(JSONSchemer.openapi30)

      expect_validation({ "type" => ["string", "null"] }, nil).not_to raise_error
      expect_validation({ "type" => "string", "nullable" => true }, nil)
        .to raise_error(ActionController::OpenApi::RequestValidationError)
    end
  end
end
