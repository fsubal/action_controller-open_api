require "spec_helper"
require "tmpdir"
require "fileutils"

RSpec.describe ActionController::OpenApi::SchemaResolver do
  around do |example|
    Dir.mktmpdir do |dir|
      @tmpdir = Pathname(dir)
      example.run
    end
  end

  def create_schema(relative_path, content)
    path = @tmpdir.join(relative_path)
    FileUtils.mkdir_p(path.dirname)
    File.write(path, content)
    path
  end

  describe "#resolve" do
    it "parses and returns a JSON schema" do
      create_schema("items/show.schema.json", '{"summary": "Show item"}')
      resolver = described_class.new

      result = resolver.resolve("items", "show", [@tmpdir])

      expect(result).to eq({ "summary" => "Show item" })
    end

    it "parses and returns a YAML schema" do
      create_schema("items/show.schema.yaml", "summary: Show item\n")
      resolver = described_class.new

      result = resolver.resolve("items", "show", [@tmpdir])

      expect(result).to eq({ "summary" => "Show item" })
    end

    it "parses and returns a JSONC schema" do
      create_schema("items/show.schema.jsonc", <<~JSONC)
        {
          // comments are allowed
          "summary": "Show item", /* and trailing commas */
        }
      JSONC
      resolver = described_class.new

      result = resolver.resolve("items", "show", [@tmpdir])

      expect(result).to eq({ "summary" => "Show item" })
    end

    it "returns nil when no schema exists" do
      resolver = described_class.new

      expect(resolver.resolve("items", "show", [@tmpdir])).to be_nil
    end

    it "caches resolved schemas" do
      create_schema("items/show.schema.json", '{"summary": "Show item"}')
      resolver = described_class.new

      result1 = resolver.resolve("items", "show", [@tmpdir])
      result2 = resolver.resolve("items", "show", [@tmpdir])

      expect(result1).to equal(result2)
    end

    it "caches nil results" do
      resolver = described_class.new

      resolver.resolve("items", "show", [@tmpdir])
      # Create the file after first resolve — should still return nil due to cache
      create_schema("items/show.schema.json", '{"summary": "Show item"}')
      result = resolver.resolve("items", "show", [@tmpdir])

      expect(result).to be_nil
    end

    it "caches separately for each set of view paths" do
      create_schema("a/items/show.schema.json", '{"summary": "A"}')
      create_schema("b/items/show.schema.json", '{"summary": "B"}')
      resolver = described_class.new

      expect(resolver.resolve("items", "show", [@tmpdir.join("a")])).to eq({ "summary" => "A" })
      expect(resolver.resolve("items", "show", [@tmpdir.join("b")])).to eq({ "summary" => "B" })
    end

    context "with cache: false" do
      let(:resolver) { described_class.new(cache: false) }

      it "picks up edited schemas" do
        create_schema("items/show.schema.json", '{"summary": "Before"}')
        expect(resolver.resolve("items", "show", [@tmpdir])).to eq({ "summary" => "Before" })

        create_schema("items/show.schema.json", '{"summary": "After"}')
        expect(resolver.resolve("items", "show", [@tmpdir])).to eq({ "summary" => "After" })
      end

      it "picks up edited partials" do
        create_schema("items/show.schema.yaml", 'responses: { 200: { content: { application/json: { schema: { $ref: "./_item.schema.yaml" } } } } }')
        create_schema("items/_item.schema.yaml", "type: string")
        expect(resolver.resolve("items", "show", [@tmpdir])["$defs"]).to eq("items.item" => { "type" => "string" })

        create_schema("items/_item.schema.yaml", "type: integer")
        expect(resolver.resolve("items", "show", [@tmpdir])["$defs"]).to eq("items.item" => { "type" => "integer" })
      end

      it "picks up added and removed schemas" do
        expect(resolver.resolve("items", "show", [@tmpdir])).to be_nil

        path = create_schema("items/show.schema.json", '{"summary": "Show item"}')
        expect(resolver.resolve("items", "show", [@tmpdir])).to eq({ "summary" => "Show item" })

        path.delete
        expect(resolver.resolve("items", "show", [@tmpdir])).to be_nil
      end
    end
  end
end
