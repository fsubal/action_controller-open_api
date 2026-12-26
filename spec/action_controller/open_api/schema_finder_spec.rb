require "spec_helper"
require "tmpdir"
require "fileutils"

RSpec.describe ActionController::OpenApi::SchemaFinder do
  around do |example|
    Dir.mktmpdir do |dir|
      @tmpdir = Pathname(dir)
      example.run
    end
  end

  def create_file(relative_path, content = "{}")
    path = @tmpdir.join(relative_path)
    FileUtils.mkdir_p(path.dirname)
    File.write(path, content)
    path
  end

  describe "#find" do
    it "finds a .schema.json file" do
      create_file("items/show.schema.json")
      finder = described_class.new([@tmpdir])

      result = finder.find("items", "show")

      expect(result).to eq @tmpdir.join("items/show.schema.json")
    end

    it "finds a .schema.jsonc file" do
      create_file("items/show.schema.jsonc")
      finder = described_class.new([@tmpdir])

      result = finder.find("items", "show")

      expect(result).to eq @tmpdir.join("items/show.schema.jsonc")
    end

    it "finds a .schema.yaml file" do
      create_file("items/show.schema.yaml")
      finder = described_class.new([@tmpdir])

      result = finder.find("items", "show")

      expect(result).to eq @tmpdir.join("items/show.schema.yaml")
    end

    it "finds a .schema.yml file" do
      create_file("items/index.schema.yml")
      finder = described_class.new([@tmpdir])

      result = finder.find("items", "index")

      expect(result).to eq @tmpdir.join("items/index.schema.yml")
    end

    it "prefers .schema.json over .schema.yaml" do
      create_file("items/show.schema.json")
      create_file("items/show.schema.yaml")
      finder = described_class.new([@tmpdir])

      result = finder.find("items", "show")

      expect(result).to eq @tmpdir.join("items/show.schema.json")
    end

    it "prefers .schema.jsonc over .schema.yaml" do
      create_file("items/show.schema.jsonc")
      create_file("items/show.schema.yaml")
      finder = described_class.new([@tmpdir])

      result = finder.find("items", "show")

      expect(result).to eq @tmpdir.join("items/show.schema.jsonc")
    end

    it "returns nil when no schema file exists" do
      finder = described_class.new([@tmpdir])

      expect(finder.find("items", "show")).to be_nil
    end

    it "searches multiple view_paths and returns the first match" do
      Dir.mktmpdir do |dir2|
        tmpdir2 = Pathname(dir2)
        create_file("items/show.schema.json")
        path2 = tmpdir2.join("items/show.schema.json")
        FileUtils.mkdir_p(path2.dirname)
        File.write(path2, "{}")

        finder = described_class.new([@tmpdir, tmpdir2])
        result = finder.find("items", "show")

        expect(result).to eq @tmpdir.join("items/show.schema.json")
      end
    end

    it "handles nested controller paths" do
      create_file("admin/items/show.schema.json")
      finder = described_class.new([@tmpdir])

      result = finder.find("admin/items", "show")

      expect(result).to eq @tmpdir.join("admin/items/show.schema.json")
    end
  end

  describe "a file with a leading underscore" do
    it "is ignored by #find, with a warning the first time" do
      create_file("items/_show.schema.yaml", "responses: {}")
      finder = described_class.new([@tmpdir])

      expect { expect(finder.find("items", "show")).to be_nil }
        .to output(%r{Ignored .*/items/_show\.schema\.yaml: .* Rename it to show\.schema\.yaml}).to_stderr
      expect { finder.find("items", "show") }.not_to output.to_stderr
    end

    it "is ignored by #find_all, with a warning" do
      create_file("items/_show.schema.yaml", "responses: {}")
      create_file("items/index.schema.yaml")
      finder = described_class.new([@tmpdir])

      results = nil
      expect { results = finder.find_all }.to output(/Rename it to show\.schema\.yaml/).to_stderr
      expect(results.map { |r| r[:action_name] }).to eq ["index"]
    end

    it "is ignored without a warning if it is a partial" do
      create_file("items/_item.schema.yaml", "type: object")
      create_file("items/_broken.schema.yaml", "a: [")
      finder = described_class.new([@tmpdir])

      expect { expect(finder.find("items", "item")).to be_nil }.not_to output.to_stderr
      expect { expect(finder.find_all).to eq [] }.not_to output.to_stderr
    end
  end

  describe "#find_all" do
    it "returns all schema files across view paths" do
      create_file("items/show.schema.json")
      create_file("items/index.schema.json")
      create_file("users/create.schema.yaml")
      create_file("users/update.schema.jsonc")
      finder = described_class.new([@tmpdir])

      results = finder.find_all

      expect(results.length).to eq 4
      paths = results.map { |r| "#{r[:controller_path]}##{r[:action_name]}" }
      expect(paths).to contain_exactly("items#show", "items#index", "users#create", "users#update")
    end

    it "deduplicates schemas across multiple view paths" do
      Dir.mktmpdir do |dir2|
        tmpdir2 = Pathname(dir2)
        create_file("items/show.schema.json")
        path2 = tmpdir2.join("items/show.schema.json")
        FileUtils.mkdir_p(path2.dirname)
        File.write(path2, "{}")

        finder = described_class.new([@tmpdir, tmpdir2])
        results = finder.find_all

        expect(results.length).to eq 1
      end
    end

    it "returns empty array when no schemas exist" do
      finder = described_class.new([@tmpdir])

      expect(finder.find_all).to eq []
    end

    it "skips non-existent view paths" do
      finder = described_class.new([Pathname("/nonexistent/path")])

      expect(finder.find_all).to eq []
    end

    it "takes only the given controllers and what is below them" do
      %w[api/public/v1/items api/public api/public_internal other/api/public].each { |path| create_file("#{path}/show.schema.json") }
      results = described_class.new([@tmpdir]).find_all(controllers: ["api/public"])

      expect(results.map { |entry| entry[:controller_path] }).to contain_exactly("api/public/v1/items", "api/public")
    end
  end
end
