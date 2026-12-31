require "spec_helper"

RSpec.describe ActionController::OpenApi::Subschemas do
  it "finds every schema below one, with a JSON Pointer to it" do
    schema = {
      "properties" => { "a/b" => { "items" => { "type" => "string" } }, "items" => false },
      "allOf" => [{ "not" => {} }],
      "x-ui" => { "properties" => { "color" => {} } },
      "default" => { "items" => {} }
    }

    expect(described_class.each(schema, "/schema").map { |_, pointer| pointer }).to eq [
      "/schema", "/schema/properties/a~1b", "/schema/properties/a~1b/items", "/schema/allOf/0", "/schema/allOf/0/not"
    ]
  end

  it "finds the schemas of an operation where validation reads them" do
    operation = {
      "parameters" => [{ "name" => "id", "schema" => { "type" => "integer" } }, "wrong"],
      "requestBody" => { "content" => { "application/json" => { "schema" => true } } },
      "responses" => { "200" => { "content" => { "application/json" => { "schema" => {} } } }, "204" => {}, "404" => nil },
      "$defs" => { "User" => {} }
    }

    expect(described_class.of_operation(operation)).to eq [
      [{ "type" => "integer" }, "/parameters/0/schema"],
      [true, "/requestBody/content/application~1json/schema"],
      [{}, "/responses/200/content/application~1json/schema"],
      [{}, "/$defs/User"]
    ]
  end
end
