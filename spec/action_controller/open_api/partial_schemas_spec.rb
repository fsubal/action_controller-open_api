require "spec_helper"
require "tmpdir"
require "fileutils"

RSpec.describe ActionController::OpenApi::PartialSchemas do
  around do |example|
    Dir.mktmpdir do |dir|
      @tmpdir = Pathname(dir)
      example.run
    end
  end

  def write(relative_path, content)
    path = @tmpdir.join(relative_path)
    FileUtils.mkdir_p(path.dirname)
    File.write(path, content.is_a?(String) ? content : JSON.generate(content))
    path
  end

  def operation(schema, **rest)
    { "responses" => { "200" => { "content" => { "application/json" => { "schema" => schema } } } } }.merge(rest.transform_keys(&:to_s))
  end

  def load(content, path = "users/show.schema.json")
    described_class.load(write(path, content), File.dirname(path))
  end

  def schema_of(loaded)
    loaded.dig("responses", "200", "content", "application/json", "schema")
  end

  it "makes a partial a definition named after its file, with its own definitions" do
    write("users/_user.schema.yaml", <<~YAML)
      type: object
      properties: { role: { $ref: "#/$defs/Role" } }
      $defs: { Role: { enum: [admin] } }
    YAML

    loaded = load(operation({ "type" => "array", "items" => { "$ref" => "./_user.schema.yaml" } }))

    expect(schema_of(loaded)).to eq("type" => "array", "items" => { "$ref" => "#/$defs/users_user" })
    expect(loaded["$defs"]).to eq(
      "users_user" => { "type" => "object", "properties" => { "role" => { "$ref" => "#/$defs/users_user_Role" } } },
      "users_user_Role" => { "enum" => ["admin"] }
    )
  end

  it "leaves an operation without partials as it is" do
    content = operation({ "$ref" => "#/$defs/User" }, '$defs': { "User" => { "type" => "object" } })

    expect(load(content)).to eq content
  end

  it "resolves references from the operation's $defs and between partials, relative to each file" do
    write("users/_user.schema.json", { "properties" => { "posts" => { "items" => { "$ref" => "../admin/posts/_post.schema.json" } } } })
    write("admin/posts/_post.schema.json", { "properties" => { "author" => { "$ref" => "../../users/_user.schema.json" } } })

    loaded = load(operation({ "$ref" => "#/$defs/A" }, '$defs': { "A" => { "$ref" => "_user.schema.json" } }))

    expect(loaded["$defs"]).to eq(
      "A" => { "$ref" => "#/$defs/users_user" },
      "users_user" => { "properties" => { "posts" => { "items" => { "$ref" => "#/$defs/admin_posts_post" } } } },
      "admin_posts_post" => { "properties" => { "author" => { "$ref" => "#/$defs/users_user" } } }
    )
  end

  it "names a partial at the top of the view path" do
    write("_error.schema.json", {})
    expect(schema_of(load(operation({ "$ref" => "../_error.schema.json" })))).to eq("$ref" => "#/$defs/error")
    expect(schema_of(load(operation({ "$ref" => "./_error.schema.json" }), "show.schema.json"))).to eq("$ref" => "#/$defs/error")
  end

  it "takes no name that is in use, even in the $defs of a schema" do
    write("users/_user.schema.json", { "type" => "string" })
    write("users/_user.schema.yaml", "type: integer")
    own = { "users_user" => { "type" => "null" } }

    loaded = load(operation({ "$defs" => own, "anyOf" => [{ "$ref" => "#/$defs/users_user" }, { "$ref" => "./_user.schema.json" }, { "$ref" => "./_user.schema.yaml" }] }))

    expect(schema_of(loaded)["anyOf"].map { |s| s["$ref"] }).to eq %w[#/$defs/users_user #/$defs/users_user2 #/$defs/users_user3]
    expect(loaded["$defs"]).to eq("users_user2" => { "type" => "string" }, "users_user3" => { "type" => "integer" })
  end

  it "leaves literals" do
    ref = { "$ref" => "./_none.schema.yaml" }
    content = operation({ "example" => ref, "properties" => { "default" => { "const" => ref } } })

    expect(load(content)).to eq content
  end

  it "refuses a reference in place of a parameter, a body, a response or its content, which nothing resolves" do
    ref = { "$ref" => "../shared/_error.schema.yaml" }
    json = { "content" => { "application/json" => ref } }

    [
      { "parameters" => [ref] },
      { "requestBody" => ref },
      { "requestBody" => json },
      { "responses" => { "404" => ref } },
      { "responses" => { "404" => json } }
    ].each do |content|
      expect { load(content) }.to raise_error(
        ActionController::OpenApi::InvalidSchemaFileError, %r{users/show\.schema\.json: \$ref "\.\./shared/_error\.schema\.yaml": only a schema}
      )
    end
  end

  it "refuses a pattern that is not a JavaScript one, naming the file it is in" do
    [{ "pattern" => '\A[a-z]+\z' }, { "patternProperties" => { '\Ax-' => {} } }, { "pattern" => "(" }].each do |schema|
      write("users/_name.schema.json", schema)

      expect { load(operation({ "$ref" => "./_name.schema.json" })) }
        .to raise_error(ActionController::OpenApi::InvalidSchemaFileError, %r{users/_name\.schema\.json: pattern.*JavaScript})
    end
  end

  it "finds a pattern wherever a schema can be, also in a parameter and in $defs" do
    ruby = { "pattern" => '\A' }
    schemas = [
      { "properties" => { "a" => ruby } }, { "items" => ruby }, { "prefixItems" => [ruby] }, { "anyOf" => [{ "not" => ruby }] },
      { "additionalProperties" => ruby }, { "propertyNames" => ruby }, { "if" => ruby }, { "properties" => { "x-a" => ruby } }
    ]
    contents = schemas.map { |schema| operation(schema) } +
               [{ "$defs" => { "A" => ruby } }, { "parameters" => [{ "name" => "a", "schema" => ruby }] }]

    contents.each { |content| expect { load(content) }.to raise_error(ActionController::OpenApi::InvalidSchemaFileError, /pattern/) }
  end

  it "leaves what is called pattern in an extension, which is data" do
    extension = { "x-ui" => { "pattern" => "(", "patternProperties" => { "(" => {} }, "schema" => { "pattern" => "(" } } }
    content = operation({ "type" => "string", "properties" => { "a" => extension } }.merge(extension)).merge(extension)
    write("users/_name.schema.json", { "type" => "string" }.merge(extension))

    expect(load(content)).to eq content
    expect(load(operation({ "$ref" => "./_name.schema.json" }))["$defs"]["users_name"]).to eq({ "type" => "string" }.merge(extension))
  end

  it "leaves a JavaScript pattern, and a property named pattern" do
    content = operation({ "properties" => { "pattern" => { "pattern" => '^\p{L}+$' } }, "example" => { "pattern" => '\A' } })

    expect(load(content)).to eq content
  end

  it "rewrites discriminators" do
    write("pets/_cat.schema.json", { "type" => "object" })
    partial = {
      "oneOf" => [{ "$ref" => "#/$defs/Dog" }, { "$ref" => "./_cat.schema.json" }, { "$ref" => "#/$defs/Fox" }],
      "discriminator" => { "propertyName" => "kind", "mapping" => { "cat" => "./_cat.schema.json", "fox" => "Fox" } },
      "$defs" => { "Dog" => {}, "Fox" => {} }
    }
    write("pets/_pet.schema.json", partial)

    loaded = load(operation({ "$ref" => "../pets/_pet.schema.json" }))

    expect(loaded["$defs"]["pets_pet"]["discriminator"]["mapping"]).to eq(
      "cat" => "#/$defs/pets_cat", "fox" => "pets_pet_Fox", "Dog" => "#/$defs/pets_pet_Dog"
    )
  end

  it "is what the validators can use, also where partials refer to each other" do
    partial = {
      "type" => "object", "required" => ["id"],
      "properties" => { "id" => { "type" => "integer" }, "manager" => { "$ref" => "./_user.schema.json" } }
    }
    write("users/_user.schema.json", partial)
    validator = ActionController::OpenApi::ResponseValidator.new(load(operation({ "$ref" => "./_user.schema.json" })))
    response = ->(body) { double(status: 200, media_type: "application/json", body: JSON.generate(body)) }

    expect { validator.validate!(response.call({ id: 1, manager: { id: 2 } })) }.not_to raise_error
    expect { validator.validate!(response.call({ id: 1, manager: { id: "2" } })) }.to raise_error(ActionController::OpenApi::ResponseValidationError)
  end

  it "keeps a name with other characters" do
    write("users/_my user.schema.json", { "type" => "integer" })
    loaded = load(operation({ "$ref" => "./_my%20user.schema.json" }))

    expect(loaded["$defs"].keys).to eq ["users_my user"]
    expect(ActionController::OpenApi::Definitions.referred_by(schema_of(loaded)["$ref"], loaded["$defs"])).to eq("type" => "integer")
  end

  describe "errors" do
    def expect_error(message, content = operation({ "$ref" => "./_user.schema.json" }))
      expect { load(content) }.to raise_error(ActionController::OpenApi::InvalidSchemaFileError, message)
    end

    it "names the file and the reference where there is no such partial" do
      expect_error(%r{users/show\.schema\.json: \$ref "\./_user\.schema\.json": .*/users/_user\.schema\.json does not exist})
    end

    it "refuses an operation, and a file without a schema" do
      write("users/_user.schema.json", { "responses" => {} })
      expect_error(/is an operation/)
      write("users/_user.schema.json", "[]")
      expect_error(/is not a schema/)
    end

    it "refuses a file outside of the view path" do
      expect_error(/is outside of/, operation({ "$ref" => "../../_user.schema.json" }))
    end

    it "refuses references inside a partial that can't be told apart from the operation's" do
      write("users/_user.schema.json", { "$ref" => "#/$defs/Role" })
      expect_error(/_user\.schema\.json: .*"Role" is not defined in \$defs/)
      write("users/_user.schema.json", { "$ref" => "#/properties/a" })
      expect_error(/can refer only to/)
    end
  end

  describe "the partials of spec/fixtures/partial_schemas, which the content mapper reads too" do
    contents = JSON.parse(File.read(File.expand_path("../../fixtures/partial_schemas/contents.json", __dir__)))
    let(:referring) { operation({ "$ref" => "./_a.schema.json" }) }

    contents["accepted"].each do |content|
      it "accepts #{content}" do
        write("users/_a.schema.json", content)
        expect(load(referring)["$defs"]).to eq("users_a" => content)
      end
    end

    contents["rejected"].each do |content|
      it "rejects #{content}" do
        write("users/_a.schema.json", content)
        expect { load(referring) }.to raise_error(ActionController::OpenApi::InvalidSchemaFileError)
      end
    end
  end

  describe "the references of spec/fixtures/partial_schemas, which the content mapper reads too" do
    refs = JSON.parse(File.read(File.expand_path("../../fixtures/partial_schemas/refs.json", __dir__)))

    before { FileUtils.cp_r("#{File.expand_path("../../fixtures/partial_schemas", __dir__)}/.", @tmpdir) }

    refs["accepted"].each do |ref|
      it("accepts #{ref}") { expect(schema_of(load(operation({ "$ref" => ref })))["$ref"]).to start_with("#/$defs/") }
    end

    refs["rejected"].each do |ref|
      it("rejects #{ref}") { expect { load(operation({ "$ref" => ref })) }.to raise_error(ActionController::OpenApi::InvalidSchemaFileError) }
    end
  end

  describe "common responses" do
    def common(schema)
      { "401" => { "content" => { "application/json" => { "schema" => schema } } } }
    end

    fixtures = JSON.parse(File.read(File.expand_path("../../fixtures/common_responses/cases.json", __dir__)))

    fixtures["applied"].each do |fixture|
      it "adds them #{fixture["name"]}, as the content mapper does" do
        fixture["files"].each { |file, content| write(file, content) }

        expect(load({ "responses" => fixture["responses"] }, "api/users/show.schema.json")["responses"].keys).to eq fixture["statuses"]
      end
    end

    fixtures["rejected"].each do |fixture|
      it "rejects #{fixture["name"]}, as the content mapper does" do
        path = write("users/_responses.schema.json", fixture["content"])

        expect { load({ "responses" => {} }) }.to raise_error(ActionController::OpenApi::InvalidSchemaFileError, /#{path}/)
      end
    end

    fixtures["rejected_schemas"].each do |fixture|
      it "rejects a schema with #{fixture["name"]}, as the content mapper does" do
        path = write("users/_responses.schema.json", common(fixture["schema"]))

        expect { load({ "responses" => {}, "$defs" => { "Error" => {} } }) }.to raise_error(ActionController::OpenApi::InvalidSchemaFileError, /#{path}/)
      end
    end

    it "resolves partials from their own file, and shares them with the operation" do
      write("shared/_error.schema.yaml", { "type" => "object" })
      write("_responses.schema.yaml", common("$ref" => "./shared/_error.schema.yaml"))

      loaded = load(operation({ "$ref" => "../shared/_error.schema.yaml" }))
      expect(loaded["$defs"]).to eq("shared_error" => { "type" => "object" })
      expect(loaded.dig("responses", "401", "content", "application/json", "schema")).to eq schema_of(loaded)
    end

    it "keeps the operation's own response" do
      write("_responses.schema.yaml", common({ "type" => "object" }))

      expect(load({ "responses" => { "401" => { "description" => "Own" } } })).to eq("responses" => { "401" => { "description" => "Own" } })
    end

    it "adds none to an operation without responses, of which validation passes all" do
      write("_responses.schema.yaml", common(true))

      expect(load({ "summary" => "Begun" })).to eq("summary" => "Begun")
    end

    it "refuses a whole response as a reference, and a pattern that isn't a JavaScript one" do
      write("_responses.schema.yaml", { "401" => { "$ref" => "./_error.schema.yaml" } })
      expect { load({ "responses" => {} }) }.to raise_error(ActionController::OpenApi::InvalidSchemaFileError, /only a schema can be a reference/)

      write("_responses.schema.yaml", common({ "pattern" => "\\A" }))
      expect { load({ "responses" => {} }) }.to raise_error(ActionController::OpenApi::InvalidSchemaFileError, /_responses.*JavaScript/)
    end

    it "is no partial to refer to" do
      write("users/_responses.schema.yaml", {})

      expect { load(operation({ "$ref" => "./_responses.schema.yaml" })) }.to raise_error(ActionController::OpenApi::InvalidSchemaFileError, /holds common responses/)
    end

    it "is among the files that the operation needs" do
      file = write("_responses.schema.yaml", common("$ref" => "./_error.schema.yaml"))
      error = write("_error.schema.yaml", {})

      expect(described_class.paths(write("users/show.schema.json", { "responses" => {} }), "users")).to eq [file, error]
    end

    it "is among them with the partials of responses that the operation has itself, as TypeScript reads the whole file" do
      file = write("_responses.schema.yaml", common("$ref" => "./_error.schema.yaml"))
      error = write("_error.schema.yaml", { "$ref" => "./_detail.schema.yaml" })
      detail = write("_detail.schema.yaml", {})

      expect(described_class.paths(write("users/show.schema.json", { "responses" => { "401" => {} } }), "users")).to eq [file, error, detail]
      expect(described_class.paths(write("users/index.schema.json", { "summary" => "Begun" }), "users")).to be_empty
    end
  end
end
