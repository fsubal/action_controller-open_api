require "spec_helper"

RSpec.describe ActionController::OpenApi::Definitions do
  describe ".bundle" do
    let(:defs) do
      {
        "User" => { "properties" => { "address" => { "$ref" => "#/$defs/Address" }, "manager" => { "$ref" => "#/$defs/User" } } },
        "Address" => { "type" => "object" },
        "Other" => { "type" => "string" }
      }
    end

    it "adds the definitions that the schema needs, also through each other" do
      schema = { "type" => "array", "items" => { "$ref" => "#/$defs/User" } }

      expect(described_class.bundle(schema, defs)).to eq schema.merge("$defs" => defs.slice("User", "Address"))
    end

    it "lets the schema's own definitions shadow them" do
      own = { "$ref" => "#/$defs/User", "$defs" => { "User" => { "type" => "integer" } } }

      expect(described_class.bundle(own, defs)).to eq own
    end

    it "takes no data for a reference, but a property of any name" do
      literal = { "const" => { "$ref" => "#/$defs/Other" }, "default" => { "mapping" => { "a" => "#/$defs/Other" } } }
      property = { "properties" => { "default" => { "$ref" => "#/$defs/Other" } } }

      expect(described_class.bundle(literal, defs)).to eq literal
      expect(described_class.bundle(property, defs)["$defs"].keys).to eq ["Other"]
    end

    it "leaves a schema without references as it is" do
      expect(described_class.bundle({ "type" => "object" }, defs)).to eq({ "type" => "object" })
    end
  end
end
