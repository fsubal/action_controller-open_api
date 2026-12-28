require "spec_helper"
require "tmpdir"
require "fileutils"
require "action_dispatch"
require "action_dispatch/routing"

RSpec.describe ActionController::OpenApi::SchemaExport do
  around do |example|
    Dir.mktmpdir do |dir|
      @root = Pathname(dir).join("app_root")
      @directory = Pathname(dir).join("out/schemas")
      example.run
    end
  end

  def create_file(file, content)
    path = @root.join(file)
    FileUtils.mkdir_p(path.dirname)
    path.binwrite(content)
  end

  def export(view_paths: [@root.join("app/views")], **options, &block)
    route_set = ActionDispatch::Routing::RouteSet.new
    route_set.draw(&block || proc { resources :users })
    stub_const("Rails", Class.new) unless defined?(Rails)
    allow(Rails).to receive(:application).and_return(double("rails_app", routes: route_set))
    described_class.new(root: @root, view_paths: view_paths, **options)
  end

  def written
    @directory.glob("**/*").select(&:file?).to_h { |path| [path.relative_path_from(@directory).to_s, path.binread] }
  end

  it "writes every schema file as it is, at its path from the root" do
    schemas = {
      "app/views/admin/users/show.schema.jsonc" => "{ /* a comment */ }\r\n",
      "app/views/users/_user.schema.yaml" => "type: object # ユーザー\n",
      "app/views/users/index.schema.json" => "{}",
      "app/views/users/show.schema.yaml" => "responses: { 200: { content: { application/json: { schema: { $ref: ./_user.schema.yaml } } } } }",
      "app/views/users/update.schema.yml" => "{}\n"
    }
    schemas.each { |file, content| create_file(file, content) }
    create_file("app/views/users/show.json.jbuilder", "json.id 1")

    export.write(@directory)

    expect(written.keys).to contain_exactly(*schemas.keys, "config/openapi_routes.json", "index.html", "openapi.json")
    expect(written.slice(*schemas.keys)).to eq(schemas.transform_values(&:b))
  end

  it "leaves the names of models out of the schema files and the document" do
    create_file("app/views/users/_user.schema.yaml", "x-model: User # our class\ntype: object # ユーザー\n")
    create_file("app/views/users/show.schema.yaml", "responses: { 200: { content: { application/json: { schema: { $ref: ./_user.schema.yaml } } } } }")
    files = export.files

    expect(files["app/views/users/_user.schema.yaml"].b).to eq "type: object # ユーザー\n".b
    expect(JSON.parse(files["openapi.json"]).dig("components", "schemas")).to eq("users_user" => { "type" => "object" })
    expect(files.values.map(&:b)).to all(satisfy { |content| !content.include?("x-model") })
  end

  it "has the routes of the application, not those in its routes file" do
    create_file("app/views/users/show.schema.yaml", "{}")
    create_file("app/views/users/orphan.schema.yaml", "{}")
    create_file("config/openapi_routes.json", "out of date")
    subject = export

    expect(JSON.parse(subject.files["config/openapi_routes.json"])["routes"]).to eq(
      "app/views/users/show.schema.yaml" => [{ "path" => "/users/{id}", "method" => "GET" }]
    )
    expect(subject.skipped.keys).to eq ["app/views/users/orphan.schema.yaml"]
  end

  it "has the document, with the given info, also in the page" do
    create_file("app/views/users/show.schema.yaml", "summary: Get a user")
    files = export(document: ActionController::OpenApi::Document.new(
      nil, info: { "title" => "My API", "version" => "2" }, security_schemes: { "bearer" => { "type" => "http" } }
    )).files

    document = JSON.parse(files["openapi.json"])
    expect(document["info"]["title"]).to eq "My API"
    expect(document["paths"]["/users/{id}"]["get"]["summary"]).to eq "Get a user"
    expect(document["components"]["securitySchemes"].keys).to eq ["bearer"]
    expect(files["index.html"]).to include "Get a user"
  end

  it "has a package.json only for an npm package" do
    expect(export.files).not_to include "package.json"

    files = export(npm_package: { "name" => "@acme/api-schemas", "version" => "1.3.0" }).files
    expect(JSON.parse(files["package.json"])).to eq("name" => "@acme/api-schemas", "version" => "1.3.0", "type" => "module")
  end

  it "takes every view path in the root, and none outside it" do
    create_file("packs/users/app/views/users/show.schema.yaml", "{}")
    create_file("../engine/app/views/users/index.schema.yaml", "{}")
    files = export(view_paths: [@root.join("packs/users/app/views"), @root.join("../engine/app/views").expand_path]).files

    expect(files.keys.grep(/schema\.yaml/)).to eq ["packs/users/app/views/users/show.schema.yaml"]
  end

  it "refuses a directory with something in it, and leaves that alone" do
    FileUtils.mkdir_p(@directory)
    export.write(@directory)
    before = written

    create_file("app/views/users/show.schema.yaml", "{}")
    expect { export.write(@directory) }.to raise_error(described_class::DirectoryNotEmptyError, %r{out/schemas is not empty})
    expect(written).to eq before
  end

  it "writes nothing where a schema file can't be read" do
    create_file("app/views/users/show.schema.yaml", "responses: [")

    expect { export.write(@directory) }.to raise_error(ActionController::OpenApi::InvalidSchemaFileError)
    expect(@directory).not_to exist
  end

  it "has only the given controllers, with the partials they refer to" do
    ref = ->(file) { "responses: { 200: { content: { application/json: { schema: { $ref: #{file} } } } } }" }
    create_file("app/views/api/public/items/show.schema.yaml", ref.call("../../../shared/_item.schema.yaml"))
    create_file("app/views/api/public/items/orphan.schema.yaml", "{}")
    create_file("app/views/api/public/items/_unused.schema.yaml", "type: string")
    create_file("app/views/shared/_item.schema.yaml", "properties: { owner: { $ref: ./_owner.schema.yaml } }")
    create_file("app/views/shared/_owner.schema.yaml", "type: string")
    create_file("app/views/shared/_secret.schema.yaml", "type: string")
    create_file("app/views/api/private/users/show.schema.yaml", ref.call("../../../shared/_secret.schema.yaml"))
    create_file("app/views/api/private/users/orphan.schema.yaml", "{}")
    subject = export(document: ActionController::OpenApi::Document.new(:public, controllers: ["api/public"])) do
      get "/items/:id", to: "api/public/items#show"
      get "/users/:id", to: "api/private/users#show"
    end
    files = subject.files

    expect(files.keys.grep(/schema/)).to eq %w[
      app/views/api/public/items/orphan.schema.yaml
      app/views/api/public/items/show.schema.yaml
      app/views/shared/_item.schema.yaml
      app/views/shared/_owner.schema.yaml
    ]
    expect(JSON.parse(files["config/openapi_routes.json"])["routes"].keys).to eq ["app/views/api/public/items/show.schema.yaml"]
    expect(JSON.parse(files["openapi.json"])["paths"].keys).to eq ["/items/{id}"]
    expect(subject.skipped.keys).to eq ["app/views/api/public/items/orphan.schema.yaml"]
    expect(files.values.join).not_to match(/secret|private/)
  end
end
