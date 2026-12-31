require "spec_helper"

RSpec.describe ActionController::OpenApi::SchemaValidator do
  def errors(schema, value, defs: {})
    described_class.new(schema, defs).errors(value).map { |error| error.except("details") }
  end

  def places(schema, value, **options)
    errors(schema, value, **options).map { |error| error.values_at("pointer", "type") }
  end

  it "has a message, a pointer to the value and the keyword" do
    schema = { "properties" => { "items" => { "items" => { "properties" => { "age" => { "type" => "integer" } } } } } }

    expect(errors(schema, { "items" => [{}, { "age" => "x" }] })).to eq [
      { "error" => "value at `/items/1/age` is not an integer", "pointer" => "/items/1/age", "type" => "type" }
    ]
  end

  it "has one for each missing property, where it would be" do
    schema = { "properties" => { "a" => { "required" => ["b", "c/d~e"] } } }

    expect(errors(schema, { "a" => {} })).to eq [
      { "error" => "object at `/a` is missing required properties: b", "pointer" => "/a/b", "type" => "required" },
      { "error" => "object at `/a` is missing required properties: c/d~e", "pointer" => "/a/c~1d~0e", "type" => "required" }
    ]
    expect(described_class.new(schema, {}).errors({ "a" => {} }).filter_map { |error| error["details"] }.size).to eq 1
  end

  it "keeps a message that the schema gives" do
    schema = { "required" => %w[a b], "x-error" => "fill it in" }

    expect(errors(schema, {}).map { |error| error["error"] }).to eq ["fill it in", "fill it in"]
  end

  it "names the keyword, whatever json_schemer calls it" do
    {
      { "type" => "string" } => 1,
      { "type" => %w[string null] } => 1,
      { "enum" => ["a"] } => "b",
      { "const" => "a" } => "b",
      { "pattern" => "^a$" } => "b",
      { "format" => "email" } => "b",
      { "minLength" => 2 } => "b",
      { "maximum" => 1 } => 2,
      { "uniqueItems" => true } => [1, 1]
    }.each { |schema, value| expect(places(schema, value)).to eq [["", schema.keys.first]] }
  end

  it "names the keyword that allows no more, or schema where the value's own is false" do
    expect(places({ "properties" => { "a" => {} }, "additionalProperties" => false }, { "b" => 1 })).to eq [["/b", "additionalProperties"]]
    expect(places({ "unevaluatedProperties" => false }, { "b" => 1 })).to eq [["/b", "unevaluatedProperties"]]
    expect(places({ "properties" => { "a" => false } }, { "a" => 1 })).to eq [["/a", "schema"]]
  end

  it "tells a keyword from a property or a definition of the same name" do
    %w[items additionalProperties unevaluatedProperties unevaluatedItems].each do |name|
      expect(places({ "properties" => { name => false } }, { name => 1 })).to eq [["/#{name}", "schema"]]
      expect(places({ "$ref" => "#/$defs/#{name}" }, 1, defs: { name => false })).to eq [["", "schema"]]
    end

    closed = { "additionalProperties" => false }
    expect(places({ "properties" => { "properties" => closed } }, { "properties" => { "a" => 1 } })).to eq [["/properties/a", "additionalProperties"]]
    expect(places({ "allOf" => [closed] }, { "a" => 1 })).to eq [["/a", "additionalProperties"]]
    expect(places({ "items" => { "items" => false } }, [[1]])).to eq [["/0/0", "items"]]
  end

  it "resolves the operation's definitions, which the schema's own shadow" do
    schema = { "properties" => { "a" => { "$ref" => "#/$defs/A" }, "b" => { "$ref" => "#/$defs/B" } }, "$defs" => { "B" => { "type" => "string" } } }

    expect(places(schema, { "a" => "x", "b" => "x" }, defs: { "A" => { "type" => "integer" }, "B" => { "type" => "integer" } }))
      .to eq [["/a", "type"]]
  end
end
