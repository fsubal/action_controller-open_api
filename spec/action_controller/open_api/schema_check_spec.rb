require "spec_helper"
require "tmpdir"
require "fileutils"
require "active_support/core_ext/string/inflections" # which `resources` needs
require "action_dispatch"
require "action_dispatch/routing"

RSpec.describe ActionController::OpenApi::SchemaCheck do
  around do |example|
    Dir.mktmpdir do |dir|
      @root = Pathname(dir).join("app_root")
      FileUtils.mkdir_p(@root)
      example.run
    end
  end

  let(:at) { "/responses/200/content/application~1json/schema" }
  let(:configuration) { ActionController::OpenApi::Configuration.new }

  before { draw { resources :items } }

  def draw(&block)
    route_set = ActionDispatch::Routing::RouteSet.new
    route_set.draw(&block)
    stub_const("Rails", Class.new) unless defined?(Rails)
    allow(Rails).to receive(:application).and_return(double("rails_app", routes: route_set))
  end

  def write(file, content)
    path = @root.join(file)
    FileUtils.mkdir_p(path.dirname)
    File.write(path, content.is_a?(String) ? content : JSON.generate(content))
  end

  # A file of the views. The other actions of its controller are of no interest here.
  def write_schema(file, content)
    write("app/views/#{file}", content)
  end

  def responses(schema)
    { "responses" => { "200" => { "content" => { "application/json" => { "schema" => schema } } } } }
  end

  def path_parameter(name)
    { "name" => name, "in" => "path", "required" => true, "schema" => { "type" => "integer" } }
  end

  def check(view_paths: [@root.join("app/views")])
    ActionController::OpenApi::SchemaCheck.new(root: @root, view_paths: view_paths, configuration: configuration)
  end

  def problems(except: ["missing-schema"])
    check.problems.reject { |problem| except.include?(problem.id) }
  end

  def summary(...)
    problems(...).map { |problem| [problem.file.delete_prefix("app/views/"), problem.id, problem.pointer] }
  end

  it "finds nothing wrong with correct files" do
    write_schema("items/show.schema.yaml", { "parameters" => [path_parameter("id")] }.merge(responses("$ref" => "./_item.schema.yaml")))
    write_schema("_responses.schema.yaml", { "400" => { "content" => { "application/json" => { "schema" => { "$ref" => "./items/_item.schema.yaml" } } } } })
    write_schema("items/_item.schema.yaml", { "type" => "object", "required" => ["id"], "properties" => { "id" => { "type" => "integer", "x-ui" => { "color" => 1 } } } })

    expect(problems).to be_empty
    expect(check).not_to be_failed
    expect(check.files.size).to eq 3
  end

  describe "invalid-file" do
    it "reports a file that can't be parsed, and goes on with the others" do
      write_schema("items/create.schema.json", "{")
      write_schema("items/index.schema.yaml", "- a list")
      write_schema("items/show.schema.yaml", "")

      expect(summary).to eq [
        ["items/create.schema.json", "invalid-file", ""], ["items/index.schema.yaml", "invalid-file", ""], ["items/show.schema.yaml", "invalid-file", ""]
      ]
    end

    it "reports a partial once, though several files refer to it" do
      %w[index create].each { |action| write_schema("items/#{action}.schema.yaml", responses("$ref" => "./_item.schema.yaml")) }
      write_schema("items/_item.schema.yaml", { "type" => "string", "pattern" => "\\A" })

      expect(summary).to eq [["items/_item.schema.yaml", "invalid-file", ""]]
      expect(problems.first.message).to include "is not a JavaScript regular expression"
    end

    it "reports a partial that no file refers to" do
      write_schema("items/_item.schema.yaml", { "$ref" => "./_nothing.schema.yaml" })

      expect(summary).to eq [["items/_item.schema.yaml", "invalid-file", ""]]
      expect(problems.first.message).to include "does not exist"
    end
  end

  describe "file-name-mismatch" do
    it "reports an operation in a file with a partial's name" do
      write_schema("items/_show.schema.yaml", { "responses" => {} })

      expect(summary).to eq [["items/_show.schema.yaml", "file-name-mismatch", ""]]
      expect(problems.first.message).to end_with "Rename it to show.schema.yaml"
    end

    it "reports a schema in a file with an operation's name" do
      write_schema("items/item.schema.yaml", { "type" => "object" })

      expect(summary).to eq [["items/item.schema.yaml", "file-name-mismatch", ""]]
      expect(problems.first.message).to include("the operation of items#item").and end_with("Rename it to _item.schema.yaml to make it a partial")
    end

    it "accepts an operation that is only begun" do
      write_schema("items/index.schema.yaml", { "summary" => "All items" })

      expect(problems).to be_empty
    end
  end

  describe "invalid-schema" do
    it "reports once what JSON Schema doesn't allow, where it is" do
      write_schema("items/index.schema.yaml", responses("properties" => { "a" => { "type" => "strng" }, "b" => { "required" => true } }))

      expect(summary).to eq [
        ["items/index.schema.yaml", "invalid-schema", "#{at}/properties/a/type"], ["items/index.schema.yaml", "invalid-schema", "#{at}/properties/b/required"]
      ]
      expect(problems.first.message).to start_with "The value is not one of"
    end

    it "reports it in a partial's file only" do
      write_schema("items/index.schema.yaml", responses("$ref" => "./_item.schema.yaml"))
      write_schema("items/_item.schema.yaml", { "type" => "strng" })

      expect(summary).to eq [["items/_item.schema.yaml", "invalid-schema", "/type"]]
    end
  end

  describe "unknown-keyword" do
    it "reports misspelt keywords and those of other dialects" do
      write_schema("items/index.schema.yaml", responses("requird" => ["a"], "items" => { "nullable" => true }, "x-note" => 1))

      expect(problems.map { |problem| [problem.id, problem.pointer] }).to eq [["unknown-keyword", "#{at}/requird"], ["unknown-keyword", "#{at}/items/nullable"]]
      expect(problems.first.message).to end_with 'Did you mean "required"?'
      expect(problems.last.message).to include '[string, "null"]'
    end

    it "reports a misspelt field of the operation" do
      write_schema("items/index.schema.yaml", { "reponses" => {}, "x-note" => 1 })

      expect(summary).to eq [["items/index.schema.yaml", "unknown-keyword", "/reponses"]]
    end

    it "leaves alone names and data that look like keywords" do
      write_schema("items/index.schema.yaml", responses("properties" => { "nullable" => {} }, "default" => { "requird" => 1 }, "examples" => [{ "requird" => 1 }]))

      expect(problems).to be_empty
    end
  end

  describe "unresolved-ref" do
    it "reports references that lead nowhere" do
      operation = responses("anyOf" => [{ "$ref" => "#/$defs/Itm" }, { "$ref" => "#/components/schemas/Item" }, { "$ref" => "./_item.yaml" }, { "$ref" => "#/$defs/Item" }])
      write_schema("items/index.schema.yaml", operation.merge("$defs" => { "Item" => {} }))

      expect(problems.map(&:id).uniq).to eq ["unresolved-ref"]
      expect(problems.map(&:pointer)).to eq ["#{at}/anyOf/0/$ref", "#{at}/anyOf/1/$ref", "#{at}/anyOf/2/$ref"]
      expect(problems.first.message).to eq '"Itm" is not defined in $defs. Did you mean "Item"?'
    end

    it "reports one in a partial once, where reading the partial fails too" do
      write_schema("items/index.schema.yaml", responses("$ref" => "./_item.schema.yaml"))
      write_schema("items/_item.schema.yaml", { "$ref" => "#/$defs/Missing" })

      expect(summary).to eq [["items/_item.schema.yaml", "unresolved-ref", "/$ref"]]
    end

    it "doesn't hide another reason why the partial can't be read" do
      write_schema("items/_item.schema.yaml", { "$ref" => "#/$defs/Missing", "pattern" => "\\A" })

      expect(problems.map(&:id)).to eq %w[unresolved-ref invalid-file]
    end
  end

  describe "path-parameter" do
    it "reports a name that isn't in the path, with the one that is" do
      draw { resources(:designs) { resource :title, only: :update, controller: "designs/titles" } }
      write_schema("designs/titles/update.schema.json", { "parameters" => [path_parameter("id")] })

      expect(summary).to eq [["designs/titles/update.schema.json", "path-parameter", "/parameters/0"]]
      expect(problems.first.message).to eq '"id" is not in the path /designs/{design_id}/title. Did you mean "design_id"?'
    end

    it "reports one that the schema doesn't declare" do
      write_schema("items/show.schema.yaml", { "responses" => {} })

      expect(summary).to eq [["items/show.schema.yaml", "path-parameter", "/parameters"]]
    end

    it "accepts an operation that fits one of several routes" do
      draw do
        resources :items, only: :index
        resources(:users) { resources :items, only: :index }
      end
      write_schema("items/index.schema.yaml", { "parameters" => [path_parameter("user_id")] })

      expect(problems).to be_empty
    end

    it "accepts an optional segment, declared or not, and a glob" do
      draw do
        get "(/:locale)/items", to: "items#index"
        get "(/:locale)/news", to: "items#news"
        get "/files/*rest", to: "items#file"
      end
      write_schema("items/index.schema.yaml", { "parameters" => [path_parameter("locale")] })
      write_schema("items/news.schema.yaml", { "responses" => {} })
      write_schema("items/file.schema.yaml", { "parameters" => [path_parameter("rest")] })

      expect(problems).to be_empty
    end
  end

  describe "warnings" do
    it "warns of a schema with no route" do
      write_schema("items/search.schema.yaml", { "responses" => {} })

      expect(summary).to eq [["items/search.schema.yaml", "no-route", ""]]
      expect(check).not_to be_failed
    end

    it "warns of a name in required that isn't in properties, unless another schema may have it" do
      required = { "required" => %w[id nme], "properties" => { "id" => {}, "name" => {} } }
      write_schema("items/index.schema.yaml", responses(required))
      write_schema("items/create.schema.yaml", responses(required.merge("allOf" => [{}])))

      expect(summary).to eq [["items/index.schema.yaml", "required-not-listed", "#{at}/required"]]
      expect(problems.first.message).to end_with 'Did you mean "name"?'
      expect(check).not_to be_failed
    end

    it "warns of actions with no schema only where others of the controller have one" do
      draw do
        resources :items, only: %i[index new edit create]
        resources :users
      end
      write_schema("items/index.schema.yaml", { "responses" => {} })

      expect(summary(except: [])).to eq [["items/create.schema.{json,jsonc,yaml,yml}", "missing-schema", ""]]
    end

    it "warns of them in the controllers of a document too" do
      draw { namespace(:api) { resources :users, only: :index } }
      configuration.document(:public) { |document| document.controllers = ["api"] }

      expect(summary(except: [])).to eq [["api/users/index.schema.{json,jsonc,yaml,yml}", "missing-schema", ""]]
    end
  end

  describe "common responses" do
    it "says where their schemas are wrong, once" do
      write_schema("items/index.schema.yaml", { "responses" => {} })
      write_schema("_responses.schema.yaml", { "401" => { "content" => { "application/json" => { "schema" => { "nullable" => true, "items" => { "$ref" => "#/$defs/Error" } } } } } })

      pointer = "/401/content/application~1json/schema"
      expect(summary).to eq [["_responses.schema.yaml", "unknown-keyword", "#{pointer}/nullable"], ["_responses.schema.yaml", "unresolved-ref", "#{pointer}/items/$ref"]]
    end

    it "reports a file that holds something else, though no operation is below" do
      write_schema("a/_responses.schema.yaml", { "type" => "object" })
      write_schema("b/_responses.schema.yaml", { "responses" => { "401" => {} } })
      write_schema("c/_responses.schema.yaml", { "4xx" => {} })

      expect(summary).to eq [
        ["a/_responses.schema.yaml", "file-name-mismatch", ""], ["b/_responses.schema.yaml", "file-name-mismatch", ""], ["c/_responses.schema.yaml", "invalid-file", ""]
      ]
    end

    it "says so once where operations are below" do
      %w[index create].each { |action| write_schema("items/#{action}.schema.yaml", { "responses" => {} }) }
      write_schema("_responses.schema.yaml", { "type" => "object" })

      expect(summary).to eq [["_responses.schema.yaml", "file-name-mismatch", ""]]
    end
  end

  describe "reserved-name" do
    it "warns of a partial whose name may get a meaning of its own, as _responses has" do
      write_schema("_headers.schema.yaml", { "type" => "string" })
      write_schema("items/_parameters.schema.json", { "type" => "string" })
      write_schema("items/_securitySchemes.schema.yaml", { "type" => "string" })

      expect(summary).to eq [
        ["_headers.schema.yaml", "reserved-name", ""],
        ["items/_parameters.schema.json", "reserved-name", ""],
        ["items/_securitySchemes.schema.yaml", "reserved-name", ""]
      ]
      expect(check).not_to be_failed
    end

    it "still checks what the partial holds" do
      write_schema("_headers.schema.yaml", { "type" => "string", "nullable" => true })

      expect(summary).to contain_exactly(["_headers.schema.yaml", "reserved-name", ""], ["_headers.schema.yaml", "unknown-keyword", "/nullable"])
    end

    it "is quiet about names that are only similar, and actions" do
      write_schema("items/_header.schema.yaml", { "type" => "string" })
      write_schema("items/_parameters_list.schema.yaml", { "type" => "string" })
      write_schema("items/headers.schema.yaml", responses({ "type" => "string" }))
      draw { get "items/headers" => "items#headers" }

      expect(summary).to be_empty
    end

    it "asks only for the leading underscore to go where the file holds an operation" do
      write_schema("items/_parameters.schema.yaml", responses({ "type" => "string" }))

      expect(summary).to eq [["items/_parameters.schema.yaml", "file-name-mismatch", ""]]
    end
  end

  describe "undeclared-400" do
    before { write_schema("items/create.schema.yaml", { "requestBody" => { "content" => {} }, "responses" => { "201" => {} } }) }

    it "warns of an operation that takes a body" do
      expect(summary).to eq [["items/create.schema.yaml", "undeclared-400", "/responses"]]
      expect(check).not_to be_failed
    end

    it "accepts the status as a common response" do
      write_schema("_responses.schema.yaml", { "4XX" => {} })

      expect(problems).to be_empty
    end

    it "accepts one that takes nothing, or declares no responses" do
      write_schema("items/create.schema.yaml", { "requestBody" => { "content" => {} } })
      write_schema("items/index.schema.yaml", { "parameters" => [], "responses" => { "200" => {} } })

      expect(problems).to be_empty
    end
  end

  describe "stale-document" do
    def write_document(file = "public/openapi/openapi.json", **options)
      write(file, ActionController::OpenApi::DocumentBuilder.new(view_paths: [@root.join("app/views")], **options).to_json)
    end

    it "accepts a current document" do
      write_schema("items/index.schema.yaml", { "responses" => {} })
      write_document

      expect(problems).to be_empty
    end

    it "says which operations differ" do
      write_schema("items/index.schema.yaml", { "summary" => "Old", "responses" => {} })
      write_schema("items/create.schema.yaml", { "responses" => {} })
      write_document
      write_schema("items/index.schema.yaml", { "summary" => "New", "responses" => {} })
      write_schema("items/new.schema.yaml", { "responses" => {} })
      FileUtils.rm(@root.join("app/views/items/create.schema.yaml"))

      expect(summary).to eq [["public/openapi/openapi.json", "stale-document", ""]]
      expect(problems.first.message.lines(chomp: true)).to eq [
        "Missing: GET /items/new", "No longer there: POST /items", "Changed: GET /items", "Run `bin/rails action_controller_openapi:precompile`"
      ]
    end

    it "names only the first of many" do
      draw { 12.times { |number| get "/#{number}", to: "items#a#{number}" } }
      write_document
      12.times { |number| write_schema("items/a#{number}.schema.yaml", { "responses" => {} }) }

      expect(problems.first.message.lines.first).to end_with ", and 2 more\n"
    end

    it "reports a file that is no document" do
      write("public/openapi/openapi.json", "{")

      expect(problems.first.message).to start_with "It is not an OpenAPI document"
    end

    it "reads each of several documents" do
      configuration.document(:public) { |document| document.controllers = ["items"] }
      write_schema("items/index.schema.yaml", { "responses" => {} })
      write("public/openapi/openapi.json", "{}")
      write("public/openapi/public/openapi.json", '{ "paths": {} }')

      expect(summary).to eq [["public/openapi/openapi.json", "stale-document", ""], ["public/openapi/public/openapi.json", "stale-document", ""]]
      expect(problems.last.message).to end_with "Run `DOCUMENT=public bin/rails action_controller_openapi:precompile`"
    end

    ["{", "[]", '"text"', "null"].each do |content|
      it "leaves it until the schema files can be read, and hold no #{content}" do
        write_schema("items/index.schema.json", content)
        write("public/openapi/openapi.json", "{}")

        expect(problems.map(&:id)).to eq %w[invalid-file]
      end
    end

    { "parameters" => { "id" => {} }, "$defs" => [], "requestBody" => "text", "responses" => [] }.each do |key, value|
      it "leaves it until #{key} has the right type, which is reported" do
        write_schema("items/index.schema.json", { "summary" => "All items", key => value })
        write("public/openapi/openapi.json", "{}")

        expect(summary).to eq [["items/index.schema.json", "invalid-file", "/#{key}"]]
      end
    end
  end

  it "reports a routes file that is out of date" do
    write_schema("items/index.schema.yaml", { "responses" => {} })
    write("config/openapi_routes.json", '{ "version": 1, "routes": {} }')

    expect(summary).to eq [["config/openapi_routes.json", "stale-routes", ""]]
    expect(problems.first.message).to end_with "Run `bin/rails action_controller_openapi:routes`"
  end

  it "leaves out the view paths of engines" do
    write("../engine/app/views/items/index.schema.json", "{")

    expect(check(view_paths: [@root.join("../engine/app/views").cleanpath]).problems).to be_empty
  end

  describe ActionController::OpenApi::SchemaCheck::Report do
    before do
      write_schema("items/item.schema.yaml", { "type" => "object" })
      write_schema("items/search.schema.yaml", { "responses" => {} })
      draw {}
    end

    it "groups the problems by file" do
      expect(described_class.new(check).to_s).to eq <<~TEXT
        app/views/items/item.schema.yaml
          error    file-name-mismatch
                   Without a leading underscore this is the operation of items#item, but it holds a schema.
                   Rename it to _item.schema.yaml to make it a partial

        app/views/items/search.schema.yaml
          warning  no-route
                   No route leads to items#search

        2 schema files checked: 1 error, 1 warning
      TEXT
    end

    it "has them as JSON" do
      expect(JSON.parse(described_class.new(check).to_s("json")).last).to eq(
        "file" => "app/views/items/search.schema.yaml", "severity" => "warning", "id" => "no-route", "pointer" => "", "message" => "No route leads to items#search"
      )
    end
  end
end
