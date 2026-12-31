require "spec_helper"
require "action_controller"
require "action_dispatch"
require "rack/test"
require "timeout"

RSpec.describe ActionController::OpenApi::ActionParameter do
  let(:string) { { "type" => "string" } }
  let(:integer) { { "type" => "integer" } }

  def object(properties)
    { "type" => "object", "properties" => properties }
  end

  def array(items)
    { "type" => "array", "items" => items }
  end

  def ref(name)
    { "$ref" => "#/$defs/#{name}" }
  end

  def permit_body(body_schema, values, defs: {}, media_type: "application/json")
    schema = { "requestBody" => { "content" => { media_type => { "schema" => body_schema } } } }
    described_class.new(schema, defs: defs, media_type: media_type).permit_body(values).to_h
  end

  # What is kept of `value` for a property with this schema, nil if nothing.
  def kept(schema, value, defs: {})
    permit_body({ "properties" => { "x" => schema } }, { "x" => value }, defs: defs)["x"]
  end

  describe "#permit_body" do
    it "keeps declared scalars, also null, and drops other keys" do
      schema = object("name" => string, "age" => integer, "missing" => string)

      expect(permit_body(schema, { "name" => "a", "age" => nil, "admin" => true })).to eq("name" => "a", "age" => nil)
    end

    it "returns parameters that are permitted at every level" do
      schema = { "requestBody" => { "content" => { "application/json" => { "schema" => object("x" => array(array(object("a" => string)))) } } } }
      params = described_class.new(schema).permit_body({ "x" => [[{ "a" => "1" }]] })

      expect(params).to be_permitted
      expect(params[:x][0][0]).to be_permitted
    end

    it "keeps nested objects and arrays, without what they don't declare" do
      address = object("city" => string)

      expect(kept(address, { "city" => "a", "admin" => true })).to eq("city" => "a")
      expect(kept(array(string), %w[a b])).to eq %w[a b]
      expect(kept(array(string), [])).to eq []
      expect(kept(array(address), [{ "city" => "a", "admin" => true }, { "city" => "b" }])).to eq [{ "city" => "a" }, { "city" => "b" }]
    end

    it "keeps arrays of arrays" do
      expect(kept(array(array(integer)), [[1, 2], [], [3]])).to eq [[1, 2], [], [3]]
      expect(kept(array(array(object("a" => string))), [[{ "a" => "1", "admin" => true }], [{ "a" => "2" }]])).to eq [[{ "a" => "1" }], [{ "a" => "2" }]]
    end

    it "keeps free-form objects, also in arrays" do
      value = { "a" => 1, "b" => { "c" => [[2], { "d" => nil }] } }

      expect(kept({ "type" => "object" }, value)).to eq value
      expect(kept(object("a" => integer).merge("additionalProperties" => true), value)).to eq value
      expect(kept(array({ "type" => "object" }), [value, {}])).to eq [value, {}]
      expect(kept(object("a" => integer), value)).to eq("a" => 1)
      expect(kept({ "type" => "object", "additionalProperties" => false }, value)).to eq({})
    end

    it "keeps null and scalars beside objects and arrays only if the schema allows them" do
      expect(permit_body(object("x" => { "type" => %w[object null], "properties" => {} }, "y" => object({}), "z" => array(string)),
        { "x" => nil, "y" => nil, "z" => nil })).to eq("x" => nil)
      expect(kept({ "type" => %w[array string], "items" => string }, "a")).to eq "a"
      expect(kept({ "type" => %w[object array], "properties" => { "a" => string }, "items" => string }, ["a"])).to eq ["a"]
    end

    it "drops values of another shape, which the action may not have validated" do
      expect(kept(string, { "a" => 1 })).to be_nil
      expect(kept(string, ["a"])).to be_nil
      expect(kept({}, { "a" => 1 })).to be_nil
      expect(kept(object("a" => string), [{ "a" => "1" }])).to be_nil
      expect(kept(array(object("a" => string)), { "a" => "1" })).to be_nil
      expect(kept(array(string), ["a", { "admin" => true }])).to eq ["a"]
    end

    it "drops objects that aren't parameters, also in a free-form object" do
      expect(permit_body(object("x" => string), { "x" => Object.new })).to eq({})
      expect(kept({ "type" => "object" }, { "a" => Object.new, "b" => 1 })).to eq("b" => 1)
    end

    it "collects the properties of $ref, allOf, anyOf and oneOf" do
      a = object("a" => string, "o" => object("x" => string))
      b = object("b" => string, "o" => object("y" => string))
      values = { "a" => "1", "b" => "2", "o" => { "x" => "3", "y" => "4" } }

      %w[allOf anyOf oneOf].each do |key|
        expect(permit_body({ key => [ref("A"), b] }, values.merge("c" => "5"), defs: { "A" => a })).to eq values
      end
    end

    it "keeps form fields, uploaded files and the parts of a date" do
      file = Rack::Test::UploadedFile.new(StringIO.new("a"), original_filename: "a.txt")
      values = { "title" => "a", "file" => file, "on(1i)" => "2026", "on(2i)" => "12", "other(1i)" => "1", "on(3i)" => { "a" => 1 } }
      schema = object("title" => string, "file" => { "type" => "string", "format" => "binary" }, "on" => string)

      expect(permit_body(schema, values, media_type: "multipart/form-data")).to eq values.slice("title", "file", "on(1i)", "on(2i)")
    end

    it "takes the schema of the request's media type, or else JSON's" do
      content = { "application/json" => "json", "multipart/form-data" => "form", "application/x-www-form-urlencoded" => nil }
                .transform_values { |name| name && { "schema" => object(name => string) } }
      keys = lambda do |media_type|
        described_class.new({ "requestBody" => { "content" => content } }, media_type: media_type)
                       .permit_body({ "json" => "1", "form" => "2" }).keys
      end

      expect(keys.call("multipart/form-data")).to eq ["form"]
      expect(keys.call("application/x-www-form-urlencoded")).to eq ["json"]
      expect(keys.call(nil)).to eq ["json"]
    end

    it "keeps an array only where the body's schema declares one, and is an array there" do
      array = { "type" => "array", "items" => { "type" => "object", "properties" => { "a" => {} } } }
      permit = ->(schema, values) { described_class.new({ "requestBody" => { "content" => { "application/json" => { "schema" => schema } } } }).permit_body(values) }

      expect(permit.call(array, [{ "a" => 1, "b" => 2 }, 3]).map(&:to_h)).to eq [{ "a" => 1 }]
      expect(permit.call(array, { "a" => 1 })).to eq []
      expect(permit.call({ "type" => "array", "items" => { "type" => "integer" } }, [1, 2])).to eq [1, 2]
      expect(permit.call({ "properties" => { "a" => {} } }, [{ "a" => 1 }]).to_h).to eq({})
      either = { "oneOf" => [array, array["items"]] }
      expect(permit.call(either, { "a" => 1 }).to_h).to eq("a" => 1)
      expect(permit.call(either, [{ "a" => 1 }]).map(&:to_h)).to eq [{ "a" => 1 }]
    end

    it "is empty without a requestBody" do
      expect(described_class.new({ "responses" => {} }).permit_body({ "a" => 1 }).to_h).to eq({})
    end
  end

  describe "schemas that refer to themselves" do
    it "follows them as deep as the values go" do
      defs = { "Comment" => object("text" => string, "replies" => array(ref("Comment"))) }
      value = { "text" => "a", "replies" => [{ "text" => "b", "replies" => [{ "text" => "c", "replies" => [] }] }] }
      dirty = { "text" => "a", "replies" => [{ "text" => "b", "admin" => true, "replies" => [{ "text" => "c", "admin" => true, "replies" => [] }] }] }

      expect(kept(ref("Comment"), dirty, defs: defs)).to eq value
      expect(permit_body(ref("Comment"), dirty, defs: defs)).to eq value
    end

    it "doesn't take exponentially longer for deep values" do
      child = { "anyOf" => [ref("A"), ref("B")] }
      defs = { "A" => object("child" => child, "a" => string), "B" => object("child" => child, "b" => string) }
      value = 90.times.reduce({ "a" => "1", "b" => "2" }) { |inner, _| { "child" => inner } }

      Timeout.timeout(5) { expect(kept(child, value, defs: defs)).to eq value }
    end
  end

  describe "#permit_query" do
    def permit_query(parameters, values)
      described_class.new({ "parameters" => parameters }).permit_query(values).to_h
    end

    it "keeps scalars, arrays and objects of the query" do
      parameters = [
        { "name" => "page", "in" => "query", "schema" => integer },
        { "name" => "ids", "in" => "query", "schema" => array(integer) },
        { "name" => "filter", "in" => "query", "schema" => object("age" => integer) },
        { "name" => "bare", "in" => "query" }
      ]
      values = { "page" => "1", "ids" => %w[1 2], "filter" => { "age" => "3" }, "bare" => "a" }

      expect(permit_query(parameters, values.merge("other" => "b"))).to eq values
    end

    it "excludes path, header and cookie parameters, and the body" do
      parameters = %w[path header cookie query].map { |place| { "name" => place, "in" => place, "schema" => string } }

      expect(permit_query(parameters, %w[path header cookie query].to_h { |place| [place, "a"] })).to eq("query" => "a")
      expect(described_class.new({}).permit_query({ "a" => "1" }).to_h).to eq({})
    end
  end

  describe "action_on_unpermitted_parameters" do
    around do |example|
      before = ActionController::Parameters.action_on_unpermitted_parameters
      example.run
    ensure
      ActionController::Parameters.action_on_unpermitted_parameters = before
    end

    let(:schema) { object("a" => object("b" => string)) }

    it "raises as `permit` does, with keys of all levels" do
      ActionController::Parameters.action_on_unpermitted_parameters = :raise

      expect { permit_body(schema, { "a" => { "b" => "1", "c" => "2" }, "d" => "3" }) }
        .to raise_error(ActionController::UnpermittedParameters) { |e| expect(e.params).to contain_exactly("c", "d") }
      expect(permit_body(schema, { "a" => { "b" => "1" } })).to eq("a" => { "b" => "1" })
    end

    it "doesn't report always_permitted_parameters, nor keep them" do
      ActionController::Parameters.action_on_unpermitted_parameters = :raise
      always = ActionController::Parameters.always_permitted_parameters
      ActionController::Parameters.always_permitted_parameters = always + ["authenticity_token"]

      expect(permit_body(schema, { "a" => { "b" => "1" }, "authenticity_token" => "t" })).to eq("a" => { "b" => "1" })
    ensure
      ActionController::Parameters.always_permitted_parameters = always
    end

    it "notifies for the log" do
      ActionController::Parameters.action_on_unpermitted_parameters = :log
      payloads = []
      ActiveSupport::Notifications.subscribed(->(*args) { payloads << args.last }, "unpermitted_parameters.action_controller") do
        permit_body(schema, { "d" => "3" })
      end

      expect(payloads).to eq [{ keys: ["d"], context: {} }]
    end
  end
end
