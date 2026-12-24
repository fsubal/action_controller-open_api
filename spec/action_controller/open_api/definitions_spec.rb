require "spec_helper"

RSpec.describe ActionController::OpenApi::Definitions do
  describe ".referred_by" do
    it "reads the name as a URI and a JSON Pointer" do
      defs = { "My Item" => 1, "利用者" => 2, "a/b~c" => 3, "100%" => 4 }

      expect(described_class.referred_by("#/$defs/My%20Item", defs)).to eq 1
      expect(described_class.referred_by("#/%24defs/%E5%88%A9%E7%94%A8%E8%80%85", defs)).to eq 2
      expect(described_class.referred_by("#/$defs/a~1b~0c", defs)).to eq 3
      expect(described_class.referred_by("#/$defs/100%", defs)).to eq 4
    end

    it "is nil for a part of a definition" do
      expect(described_class.referred_by("#/$defs/User/properties/id", { "User" => {} })).to be_nil
    end
  end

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

    it "adds the definitions that a discriminator names" do
      schema = { "discriminator" => { "propertyName" => "kind", "mapping" => { "a" => "Address", "b" => "#/$defs/Other" } } }

      expect(described_class.bundle(schema, defs)["$defs"].keys).to eq %w[Address Other]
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
