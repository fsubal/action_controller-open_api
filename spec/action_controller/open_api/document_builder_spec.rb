require "spec_helper"
require "tmpdir"
require "fileutils"
require "action_dispatch"
require "action_dispatch/routing"

RSpec.describe ActionController::OpenApi::DocumentBuilder do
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

  def with_rails_routes(&block)
    route_set = ActionDispatch::Routing::RouteSet.new
    route_set.draw(&block)
    rails_app = double("rails_app", routes: route_set)
    stub_const("Rails", Class.new) unless defined?(Rails)
    allow(Rails).to receive(:application).and_return(rails_app)
  end

  describe "#build" do
    it "returns a valid OpenAPI 3.1.0 document structure" do
      with_rails_routes { }
      builder = described_class.new(view_paths: [@tmpdir])
      doc = builder.as_json

      expect(doc["openapi"]).to eq "3.1.0"
      expect(doc["info"]).to be_a Hash
      expect(doc["paths"]).to be_a Hash
    end

    it "uses default info when none provided" do
      with_rails_routes { }
      builder = described_class.new(view_paths: [@tmpdir])
      doc = builder.as_json

      expect(doc["info"]["title"]).to eq "API Documentation"
      expect(doc["info"]["version"]).to eq "1.0.0"
    end

    it "uses custom info when provided" do
      with_rails_routes { }
      info = { "title" => "My API", "version" => "2.0.0" }
      builder = described_class.new(view_paths: [@tmpdir], info: info)
      doc = builder.as_json

      expect(doc["info"]).to eq info
    end

    it "makes a partial one component, however many operations refer to it" do
      with_rails_routes { resources :items, only: %i[index show] }
      ref = 'responses: { 200: { content: { application/json: { schema: { $ref: "./_item.schema.yaml" } } } } }'
      create_schema("items/index.schema.yaml", ref)
      create_schema("items/show.schema.yaml", ref)
      create_schema("items/_item.schema.yaml", <<~YAML)
        properties: { size: { $ref: "#/$defs/Size" } }
        $defs: { Size: { type: integer } }
      YAML

      doc = described_class.new(view_paths: [@tmpdir]).as_json

      expect(doc["components"]["schemas"]).to eq(
        "items_item" => { "properties" => { "size" => { "$ref" => "#/components/schemas/items_item_Size" } } },
        "items_item_Size" => { "type" => "integer" }
      )
      schemas = doc["paths"].values.map { |path| path.dig("get", "responses", "200", "content", "application/json", "schema") }
      expect(schemas).to eq [{ "$ref" => "#/components/schemas/items_item" }] * 2
    end

    it "maps schema files to OpenAPI paths" do
      schema = {
        "summary" => "List items",
        "responses" => {
          "200" => {
            "content" => {
              "application/json" => {
                "schema" => { "type" => "array" }
              }
            }
          }
        }
      }
      create_schema("items/index.schema.json", JSON.generate(schema))

      with_rails_routes do
        get "/items", to: "items#index"
      end

      builder = described_class.new(view_paths: [@tmpdir])
      doc = builder.as_json

      expect(doc["paths"]["/items"]).to be_a Hash
      expect(doc["paths"]["/items"]["get"]["operationId"]).to eq "items_index"
      expect(doc["paths"]["/items"]["get"]["summary"]).to eq "List items"
      expect(doc["paths"]["/items"]["get"]["responses"]).to eq schema["responses"]
    end

    it "reads .schema.jsonc files" do
      create_schema("items/show.schema.jsonc", <<~JSONC)
        {
          // JSONC, as TypeScript content mappers can read it
          "summary": "Show item",
        }
      JSONC
      with_rails_routes do
        get "/items/:id", to: "items#show"
      end

      builder = described_class.new(view_paths: [@tmpdir])
      doc = builder.as_json

      expect(doc["paths"]["/items/{id}"]["get"]["summary"]).to eq "Show item"
    end

    it "generates operationId from controller_path and action_name" do
      create_schema("items/show.schema.json", '{"summary": "Show item"}')
      with_rails_routes do
        get "/items/:id", to: "items#show"
      end

      builder = described_class.new(view_paths: [@tmpdir])
      doc = builder.as_json

      expect(doc["paths"]["/items/{id}"]["get"]["operationId"]).to eq "items_show"
    end

    it "names an operation after its namespace too, and tags it with its controller" do
      create_schema("api/v1/items/show.schema.json", '{"summary": "Show item"}')
      with_rails_routes { get "/items/:id", to: "api/v1/items#show" }

      operation = described_class.new(view_paths: [@tmpdir]).as_json["paths"]["/items/{id}"]["get"]
      expect(operation).to include("operationId" => "api_v1_items_show", "tags" => ["api/v1/items"])
    end

    it "gives two controllers whose names differ only by a slash an operationId each" do
      create_schema("admin/items/show.schema.json", '{"summary": "a"}')
      create_schema("admin_items/show.schema.json", '{"summary": "b"}')
      with_rails_routes do
        get "/a", to: "admin/items#show"
        get "/b", to: "admin_items#show"
      end

      paths = described_class.new(view_paths: [@tmpdir]).as_json["paths"]
      expect(paths.values.map { |path| path["get"]["operationId"] }).to contain_exactly("admin_items_show", "admin_items_show2")
    end

    it "keeps an operationId of a schema file for it, whichever file comes first" do
      create_schema("a_items/show.schema.json", '{"operationId": "items_show"}')
      create_schema("items/show.schema.json", '{"summary": "default"}')
      create_schema("a/show.schema.json", '{"summary": "default"}')
      create_schema("z/show.schema.json", '{"operationId": "a_show"}')
      with_rails_routes do
        %w[a_items items a z].each { |name| get "/#{name}", to: "#{name}#show" }
      end

      paths = described_class.new(view_paths: [@tmpdir]).as_json["paths"]
      expect(paths.transform_values { |path| path["get"]["operationId"] })
        .to eq("/a_items" => "items_show", "/items" => "items_show2", "/a" => "a_show2", "/z" => "a_show")
    end

    it "includes multiple operations on the same path" do
      create_schema("items/show.schema.json", '{"summary": "Show item"}')
      create_schema("items/update.schema.json", '{"summary": "Update item"}')
      with_rails_routes do
        get "/items/:id", to: "items#show"
        patch "/items/:id", to: "items#update"
      end

      builder = described_class.new(view_paths: [@tmpdir])
      doc = builder.as_json

      path = doc["paths"]["/items/{id}"]
      expect(path["get"]["operationId"]).to eq "items_show"
      expect(path["patch"]["operationId"]).to eq "items_update"
    end

    it "skips schemas without matching routes" do
      create_schema("items/show.schema.json", '{"summary": "Show item"}')
      with_rails_routes { }

      builder = described_class.new(view_paths: [@tmpdir])
      doc = builder.as_json

      expect(doc["paths"]).to be_empty
    end

    it "includes parameters, requestBody, description, and tags" do
      schema = {
        "summary" => "Create item",
        "description" => "Creates a new item",
        "tags" => ["items"],
        "parameters" => [{ "name" => "X-Api-Key", "in" => "header" }],
        "requestBody" => { "content" => {} },
        "responses" => {}
      }
      create_schema("items/create.schema.json", JSON.generate(schema))
      with_rails_routes do
        post "/items", to: "items#create"
      end

      builder = described_class.new(view_paths: [@tmpdir])
      doc = builder.as_json

      operation = doc["paths"]["/items"]["post"]
      expect(operation["description"]).to eq "Creates a new item"
      expect(operation["tags"]).to eq ["items"]
      expect(operation["parameters"]).to eq schema["parameters"]
      expect(operation["requestBody"]).to eq schema["requestBody"]
    end

    context "with $defs" do
      let(:item_def) do
        {
          "type" => "object",
          "required" => ["id", "name"],
          "properties" => {
            "id" => { "type" => "integer" },
            "name" => { "type" => "string" }
          }
        }
      end

      it "hoists $defs into components/schemas" do
        schema = {
          "$defs" => { "Item" => item_def },
          "responses" => {
            "200" => {
              "content" => {
                "application/json" => { "schema" => { "$ref" => "#/$defs/Item" } }
              }
            }
          }
        }
        create_schema("items/index.schema.json", JSON.generate(schema))
        with_rails_routes { get "/items", to: "items#index" }

        doc = described_class.new(view_paths: [@tmpdir]).as_json

        expect(doc["components"]).to eq({ "schemas" => { "Item" => item_def } })
      end

      it "rewrites $ref '#/$defs/Foo' to '#/components/schemas/Foo' in operations" do
        schema = {
          "$defs" => { "Item" => item_def },
          "responses" => {
            "200" => {
              "content" => {
                "application/json" => { "schema" => { "$ref" => "#/$defs/Item" } }
              }
            }
          }
        }
        create_schema("items/index.schema.json", JSON.generate(schema))
        with_rails_routes { get "/items", to: "items#index" }

        doc = described_class.new(view_paths: [@tmpdir]).as_json
        ref = doc["paths"]["/items"]["get"]["responses"]["200"]["content"]["application/json"]["schema"]["$ref"]

        expect(ref).to eq "#/components/schemas/Item"
      end

      it "omits components key when no schema has $defs" do
        schema = { "responses" => { "200" => { "content" => { "application/json" => { "schema" => { "type" => "object" } } } } } }
        create_schema("items/index.schema.json", JSON.generate(schema))
        with_rails_routes { get "/items", to: "items#index" }

        doc = described_class.new(view_paths: [@tmpdir]).as_json

        expect(doc).not_to have_key("components")
      end

      it "strips $defs from the operation object" do
        schema = {
          "$defs" => { "Item" => item_def },
          "responses" => { "200" => {} }
        }
        create_schema("items/index.schema.json", JSON.generate(schema))
        with_rails_routes { get "/items", to: "items#index" }

        doc = described_class.new(view_paths: [@tmpdir]).as_json
        operation = doc["paths"]["/items"]["get"]

        expect(operation).not_to have_key("$defs")
      end

      def content(schema)
        { "content" => { "application/json" => { "schema" => schema } } }
      end

      def ref(name)
        { "$ref" => "#/$defs/#{name}" }
      end

      def build(files)
        files.each { |name, schema| create_schema("items/#{name}.schema.json", JSON.generate(schema)) }
        with_rails_routes { files.each_key { |name| get "/#{name}", to: "items##{name}" } }
        described_class.new(view_paths: [@tmpdir]).as_json
      end

      def response_ref(doc, action)
        doc["paths"]["/#{action}"]["get"]["responses"]["200"].dig("content", "application/json", "schema", "$ref")
      end

      it "rewrites references between definitions, also circular ones and a discriminator's" do
        defs = {
          "Pet" => { "oneOf" => [ref("Cat")], "discriminator" => { "propertyName" => "kind", "mapping" => { "cat" => "#/$defs/Cat" } } },
          "Cat" => { "properties" => { "friends" => { "items" => ref("Pet") } } }
        }

        schemas = build("a" => { "$defs" => defs }).dig("components", "schemas")

        expect(schemas["Pet"]["oneOf"]).to eq [{ "$ref" => "#/components/schemas/Cat" }]
        expect(schemas["Pet"]["discriminator"]["mapping"]).to eq({ "cat" => "#/components/schemas/Cat" })
        expect(schemas["Cat"]["properties"]["friends"]["items"]).to eq({ "$ref" => "#/components/schemas/Pet" })
      end

      it "keeps different definitions of one name apart, and shares the same ones" do
        a = { "$defs" => { "Item" => item_def }, "responses" => { "200" => content(ref("Item")) } }
        b = { "$defs" => { "Item" => { "type" => "string" } }, "responses" => { "200" => content(ref("Item")) } }

        doc = build("a" => a, "b" => b, "c" => a)

        expect(doc["components"]["schemas"]).to eq({ "Item" => item_def, "items_b_Item" => { "type" => "string" } })
        expect(%w[a b c].map { |action| response_ref(doc, action) })
          .to eq ["#/components/schemas/Item", "#/components/schemas/items_b_Item", "#/components/schemas/Item"]
      end

      it "points a discriminator to renamed components, by name or without a mapping" do
        file = lambda do |type, discriminator|
          pet = { "oneOf" => [ref("Cat")], "discriminator" => { "propertyName" => "kind" }.merge(discriminator) }
          { "$defs" => { "Cat" => { "type" => type } }, "responses" => { "200" => content(pet) } }
        end
        mapping = lambda do |doc, action|
          doc["paths"]["/#{action}"]["get"]["responses"]["200"].dig("content", "application/json", "schema", "discriminator", "mapping")
        end

        doc = build("a" => file.call("object", {}), "b" => file.call("string", "mapping" => { "cat" => "Cat" }), "c" => file.call("array", {}))

        expect(mapping.call(doc, "a")).to be_nil
        expect(mapping.call(doc, "b")).to eq({ "cat" => "#/components/schemas/items_b_Cat" })
        expect(mapping.call(doc, "c")).to eq({ "Cat" => "#/components/schemas/items_c_Cat" })
      end

      it "tells definitions apart by what they refer to" do
        with_address = lambda do |type|
          { "$defs" => { "User" => { "properties" => { "address" => ref("Address") } }, "Address" => { "type" => type } },
            "responses" => { "200" => content(ref("User")) } }
        end

        doc = build("a" => with_address.call("string"), "b" => with_address.call("object"))
        user = doc["components"]["schemas"][response_ref(doc, "b").split("/").last]
        address = doc["components"]["schemas"][user["properties"]["address"]["$ref"].split("/").last]

        expect(address).to eq({ "type" => "object" })
      end

      it "hoists the $defs of a schema, which shadow the operation's" do
        own = ref("Item").merge("$defs" => { "Item" => { "type" => "integer" } })
        doc = build("a" => { "$defs" => { "Item" => item_def }, "responses" => { "200" => content(own) } })

        expect(response_ref(doc, "a")).to eq "#/components/schemas/items_a_Item"
        expect(doc["components"]["schemas"]["items_a_Item"]).to eq({ "type" => "integer" })
        expect(JSON.generate(doc)).not_to include("$defs")
      end

      it "leaves data that looks like a reference as it is" do
        data = { "mapping" => { "id" => "#/$defs/Item" }, "discriminator" => { "mapping" => { "id" => "#/$defs/Item" } }, "$ref" => "#/$defs/Item" }
        literals = { "const" => data, "enum" => [data], "default" => data, "example" => data, "examples" => [data] }
        doc = build("a" => { "$defs" => { "Item" => item_def }, "responses" => { "200" => content(literals.merge("mapping" => data["mapping"])) } })

        schema = doc["paths"]["/a"]["get"]["responses"]["200"].dig("content", "application/json", "schema")
        expect(schema).to eq literals.merge("mapping" => data["mapping"])
      end

      it "rewrites references under names that are keywords elsewhere" do
        properties = %w[default const mapping discriminator properties].to_h { |name| [name, ref("Item")] }
        doc = build("a" => { "$defs" => { "Item" => item_def }, "responses" => { "default" => content({ "properties" => properties }) } })

        schema = doc["paths"]["/a"]["get"]["responses"]["default"].dig("content", "application/json", "schema")
        expect(schema["properties"].values.uniq).to eq [{ "$ref" => "#/components/schemas/Item" }]
      end

      it "names components with the characters that OpenAPI allows" do
        doc = build("a" => { "$defs" => { "My Item/v1" => item_def }, "responses" => { "200" => content(ref("My Item~1v1")) } })

        expect(response_ref(doc, "a")).to eq "#/components/schemas/My_Item_v1"
        expect(doc["components"]["schemas"].keys).to eq ["My_Item_v1"]
      end

      it "finds a definition by its percent-encoded name" do
        doc = build("a" => { "$defs" => { "My Item" => item_def }, "responses" => { "200" => content(ref("My%20Item")) } })

        expect(response_ref(doc, "a")).to eq "#/components/schemas/My_Item"
      end
    end

    it "keeps every field of the operation" do
      schema = { "operationId" => "getItem", "tags" => [], "deprecated" => true, "security" => [], "externalDocs" => { "url" => "https://example.com" }, "x-owner" => "me" }
      create_schema("items/show.schema.json", JSON.generate(schema))
      with_rails_routes { get "/items/:id", to: "items#show" }

      expect(described_class.new(view_paths: [@tmpdir]).as_json["paths"]["/items/{id}"]["get"]).to eq schema
    end

    it "defines the configured security schemes, with or without schemas" do
      schemes = { "bearer" => { "type" => "http", "scheme" => "bearer" } }
      with_rails_routes { get "/items/:id", to: "items#show" }
      build = -> { described_class.new(view_paths: [@tmpdir], security_schemes: schemes).as_json["components"] }

      expect(build.call).to eq({ "securitySchemes" => schemes })

      create_schema("items/show.schema.json", '{"$defs": {"Id": {"type": "integer"}}}')
      expect(build.call).to eq({ "schemas" => { "Id" => { "type" => "integer" } }, "securitySchemes" => schemes })
    end

    describe "query parameters" do
      let(:array) { { "type" => "array", "items" => { "type" => "integer" } } }

      def document(parameter)
        schema = { "$defs" => { "Ids" => array }, "parameters" => [{ "name" => "ids", "in" => "query" }.merge(parameter)] }
        create_schema("items/index.schema.json", JSON.generate(schema))
        with_rails_routes { get "/items", to: "items#index" }
        described_class.new(view_paths: [@tmpdir]).as_json["paths"]["/items"]["get"]["parameters"][0]
      end

      def name_of(parameter)
        document(parameter)["name"]
      end

      it "have the style that Rails reads an object by, unless they have another" do
        object = { "type" => "object", "properties" => { "name" => { "type" => "string" } } }

        expect(document("schema" => object)).to include("name" => "ids", "style" => "deepObject", "explode" => true)
        expect(document("schema" => { "type" => %w[object null] })).to include("style" => "deepObject")
        expect(document("schema" => object, "style" => "form")).to include("style" => "form")
        expect(document("schema" => object, "explode" => false)).not_to have_key("style")
        expect(document("schema" => object, "in" => "header")).not_to have_key("style")
        expect(document("schema" => { "type" => %w[object string] })).not_to have_key("style")
      end

      it "have the brackets that Rails reads an array by" do
        expect(name_of("schema" => array)).to eq "ids[]"
        expect(name_of("schema" => { "type" => %w[array null] })).to eq "ids[]"
        expect(name_of("schema" => { "$ref" => "#/$defs/Ids" })).to eq "ids[]"
        expect(name_of("schema" => { "$ref" => "#/$defs/Own", "$defs" => { "Own" => array } })).to eq "ids[]"
        expect(name_of("schema" => array, "style" => "form", "explode" => true)).to eq "ids[]"
        expect(name_of("schema" => { "type" => "array", "enum" => [["a"], ["b"]] })).to eq "ids[]"
        expect(name_of("schema" => { "anyOf" => [array, { "const" => nil }] })).to eq "ids[]"
      end

      it "keep their name otherwise" do
        expect(name_of({})).to eq "ids"
        expect(name_of("schema" => { "type" => "integer" })).to eq "ids"
        expect(name_of("schema" => { "anyOf" => [array, { "type" => "integer" }] })).to eq "ids"
        expect(name_of("schema" => { "anyOf" => [array, { "const" => "all" }] })).to eq "ids"
        expect(name_of("schema" => { "oneOf" => [array, { "enum" => %w[all none] }] })).to eq "ids"
        expect(name_of("schema" => array, "explode" => false)).to eq "ids"
        expect(name_of("schema" => array, "in" => "header")).to eq "ids"
        expect(name_of("schema" => array, "name" => "ids[]")).to eq "ids[]"
      end
    end

    describe "routes that OpenAPI has no direct form for" do
      def paths_for(schema = {}, &routes)
        create_schema("items/show.schema.json", JSON.generate(schema))
        with_rails_routes(&routes)
        described_class.new(view_paths: [@tmpdir]).as_json["paths"]
      end

      def path_parameters(*names)
        { "parameters" => names.map { |name| { "name" => name, "in" => "path", "required" => true } } }
      end

      it "leaves out an optional segment unless the schema declares its parameter" do
        routes = proc { get "(/:locale)/items(/:id)", to: "items#show" }

        expect(paths_for(&routes).keys).to eq ["/items"]
        expect(paths_for(path_parameters("locale"), &routes).keys).to eq ["/{locale}/items"]
        expect(paths_for(path_parameters("locale", "id"), &routes).keys).to eq ["/{locale}/items/{id}"]
      end

      it "writes a glob as a parameter, and nothing but optional segments as /" do
        expect(paths_for { get "/files/*path", to: "items#show" }.keys).to eq ["/files/{path}"]
        expect(paths_for { get "(/:locale)", to: "items#show" }.keys).to eq ["/"]
      end

      it "has an operation for each method of a route, with its own operationId" do
        operations = paths_for { match "/items", to: "items#show", via: [:get, :post] }["/items"]

        expect(operations.transform_values { |operation| operation["operationId"] }).to eq({ "get" => "items_show", "post" => "items_show_post" })
      end

      it "gives the second method no operationId that another action has" do
        create_schema("items/show_post.schema.json", '{"operationId": "items_show_post"}')
        operations = paths_for do
          match "/items", to: "items#show", via: [:get, :post]
          get "/other", to: "items#show_post"
        end

        expect(operations["/items"]["post"]["operationId"]).to eq "items_show_post2"
        expect(operations["/other"]["get"]["operationId"]).to eq "items_show_post"
      end
    end
  end

  describe "with controllers" do
    it "has nothing of the others, their components included" do
      schema = ->(name) { JSON.generate("$defs" => { name => { "type" => "string" } }) }
      create_schema("api/public/items/show.schema.json", schema.call("Item"))
      create_schema("api/private/users/show.schema.json", schema.call("Secret"))
      with_rails_routes do
        get "/items/:id", to: "api/public/items#show"
        get "/users/:id", to: "api/private/users#show"
      end
      document = described_class.new(view_paths: [@tmpdir], controllers: ["api/public"]).as_json

      expect(document["paths"].keys).to eq ["/items/{id}"]
      expect(document["components"]["schemas"].keys).to eq ["Item"]
    end
  end

  describe "#to_json" do
    it "returns a JSON string" do
      with_rails_routes { }
      builder = described_class.new(view_paths: [@tmpdir])
      json = builder.to_json

      parsed = JSON.parse(json)
      expect(parsed["openapi"]).to eq "3.1.0"
    end
  end
end
