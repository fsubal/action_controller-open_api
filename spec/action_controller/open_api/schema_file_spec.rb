require "spec_helper"
require "tmpdir"

RSpec.describe ActionController::OpenApi::SchemaFile do
  describe ".expected_path" do
    it "lists every extension a schema file may have" do
      expect(described_class.expected_path("admin/items", "show"))
        .to eq "app/views/admin/items/show.schema.{json,jsonc,yaml,yml}"
    end
  end

  describe ".action_name" do
    it "strips the schema extension" do
      expect(described_class.action_name("show.schema.json")).to eq "show"
      expect(described_class.action_name("show.schema.jsonc")).to eq "show"
      expect(described_class.action_name("index.schema.yml")).to eq "index"
    end
  end

  describe ".parse" do
    def parse(filename, content)
      Dir.mktmpdir do |dir|
        path = Pathname(dir).join(filename)
        path.write(content)
        described_class.parse(path)
      end
    end

    it "reads unquoted YAML response statuses as strings" do
      schema = parse("show.schema.yaml", <<~YAML)
        parameters:
          - schema: { enum: [1, 2], x-labels: { 1: one } }
        responses:
          200: { description: ok }
          "404": { description: missing }
      YAML

      expect(schema["responses"].keys).to eq %w[200 404]
      expect(schema["parameters"]).to eq [{ "schema" => { "enum" => [1, 2], "x-labels" => { "1" => "one" } } }]
    end

    it "names the file it cannot read" do
      { "a.schema.yaml" => "a: [1", "b.schema.yaml" => "a: 2024-01-01", "c.schema.json" => "{", "d.schema.jsonc" => "/*" }.each do |name, content|
        expect { parse(name, content) }.to raise_error(ActionController::OpenApi::InvalidSchemaFileError, /#{name}: (?!\(<unknown>)/)
      end
    end

    # packages/content-mapper reads the same files, and must read them alike.
    Pathname(__dir__).join("../../fixtures/schema_files").glob("*.schema.*").each do |path|
      it "reads #{path.basename} as its expected JSON" do
        expected = path.sub(/\.schema\.\w+\z/, ".expected.json")
        expect(described_class.parse(path)).to eq JSON.parse(expected.read)
      end
    end
  end
end
