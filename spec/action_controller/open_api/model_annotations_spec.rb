require "spec_helper"

RSpec.describe ActionController::OpenApi::ModelAnnotations do
  describe ".strip" do
    it "removes them at any depth, but not where they are names or data" do
      schema = {
        "x-model" => "User",
        "properties" => { "x-model" => { "type" => "string", "x-column" => false } },
        "items" => [{ "x-model" => "Item" }],
        "discriminator" => { "propertyName" => "kind", "mapping" => { "x-model" => "#/$defs/A" } },
        "example" => { "x-model" => "data" }
      }

      expect(described_class.strip(schema)).to eq(
        "properties" => { "x-model" => { "type" => "string" } },
        "items" => [{}],
        "discriminator" => { "propertyName" => "kind", "mapping" => { "x-model" => "#/$defs/A" } },
        "example" => { "x-model" => "data" }
      )
    end
  end

  describe ".strip_text" do
    def strip(file, text)
      described_class.strip_text(Pathname(file), text.b).dup.force_encoding("UTF-8")
    end

    it "keeps a file without them as it is" do
      text = "type: object # ユーザー\r\n"
      expect(strip("_user.schema.yaml", text)).to eq text
    end

    it "cuts them out of YAML and keeps the comments" do
      expect(strip("_user.schema.yaml", <<~YAML)).to eq <<~STRIPPED
        # ユーザー
        x-model: User # the model
        type: object
        properties:
          name: { type: string, x-column: full_name }
          nick: { x-column: false, type: string }
          any: { x-column: false }
          age:
            x-column: false
            type: integer # 年齢
      YAML
        # ユーザー
        type: object
        properties:
          name: { type: string }
          nick: { type: string }
          any: {  }
          age:
            type: integer # 年齢
      STRIPPED
    end

    it "cuts them out of JSON, whether first, last or alone" do
      expect(strip("_user.schema.json", <<~JSON)).to eq <<~STRIPPED
        {
          "x-model": "User",
          "properties": {
            "a": { "x-column": false },
            "b": {
              "type": "string",
              "x-column": "c"
            }
          }
        }
      JSON
        {
          "properties": {
            "a": {  },
            "b": {
              "type": "string"
            }
          }
        }
      STRIPPED
    end

    it "keeps comments in JSONC" do
      expect(strip("_user.schema.jsonc", %({\n  // A user\n  "x-model": "User", // the model\n  "type": "object",\n}\n)))
        .to eq %({\n  // A user\n  "type": "object",\n}\n)
    end

    it "writes the file anew where they can't be cut out" do
      text = "x-model: User\ndescription: 'Set x-model: User, or not'\n"
      expect(YAML.safe_load(strip("_user.schema.yaml", text))).to eq("description" => "Set x-model: User, or not")
    end
  end
end
