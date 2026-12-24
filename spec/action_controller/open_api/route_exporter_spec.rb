require "spec_helper"
require "tmpdir"
require "fileutils"
require "action_dispatch"
require "action_dispatch/routing"

RSpec.describe ActionController::OpenApi::RouteExporter do
  around do |example|
    Dir.mktmpdir do |dir|
      @root = Pathname(dir).join("app_root")
      example.run
    end
  end

  def create_schemas(*files)
    files.each do |file|
      path = @root.join(file)
      FileUtils.mkdir_p(path.dirname)
      File.write(path, "{}")
    end
  end

  def export(view_paths: [@root.join("app/views")], &block)
    route_set = ActionDispatch::Routing::RouteSet.new
    route_set.draw(&block)
    stub_const("Rails", Class.new) unless defined?(Rails)
    allow(Rails).to receive(:application).and_return(double("rails_app", routes: route_set))
    described_class.new(root: @root, view_paths: view_paths)
  end

  it "maps each schema file to the routes of its action, in order of name" do
    create_schemas("app/views/items/show.schema.yaml", "app/views/items/create.schema.jsonc", "app/views/admin/items/update.schema.yml")
    exporter = export do
      resources :items
      namespace(:admin) { resources :items }
    end

    expect(exporter.as_json["version"]).to eq 1
    expect(exporter.as_json["routes"].to_a).to eq [
      ["app/views/admin/items/update.schema.yml", [{ "path" => "/admin/items/{id}", "method" => "PATCH" }]],
      ["app/views/items/create.schema.jsonc", [{ "path" => "/items", "method" => "POST" }]],
      ["app/views/items/show.schema.yaml", [{ "path" => "/items/{id}", "method" => "GET" }]]
    ]
    expect(exporter.skipped).to be_empty
    expect(JSON.parse(exporter.to_json)).to eq exporter.as_json
  end

  it "has every route of an action, in the order of the routes" do
    create_schemas(*%w[index search update replace].map { |name| "app/views/items/#{name}.schema.yaml" })
    exporter = export do
      resources :items, only: [:index, :update]
      resources(:users) { resources :items, only: :index }
      match "/search", to: "items#search", via: [:get, :post]
      put "/replace", to: "items#replace"
    end

    expect(exporter.as_json["routes"]).to eq(
      "app/views/items/index.schema.yaml" => [{ "path" => "/items", "method" => "GET" }, { "path" => "/users/{user_id}/items", "method" => "GET" }],
      "app/views/items/replace.schema.yaml" => [{ "path" => "/replace", "method" => "PUT" }],
      "app/views/items/search.schema.yaml" => [{ "path" => "/search", "method" => "GET" }, { "path" => "/search", "method" => "POST" }],
      "app/views/items/update.schema.yaml" => [{ "path" => "/items/{id}", "method" => "PATCH" }]
    )
    expect(exporter.skipped).to be_empty
  end

  it "skips the routes that a client could not call, with the reason" do
    create_schemas(*%w[orphan optional glob any some].map { |name| "app/views/items/#{name}.schema.yaml" })
    exporter = export do
      get "(/:locale)/optional", to: "items#optional"
      get "/files/*rest", to: "items#glob"
      match "/any", to: "items#any", via: :all
      get "/some(/:page)", to: "items#some"
      get "/some", to: "items#some", as: :plain_some
    end

    expect(exporter.as_json["routes"]).to eq("app/views/items/some.schema.yaml" => [{ "path" => "/some", "method" => "GET" }])
    expect(exporter.skipped).to match(
      "app/views/items/orphan.schema.yaml" => [/no route.*items#orphan/],
      "app/views/items/optional.schema.yaml" => [/optional or a glob/],
      "app/views/items/glob.schema.yaml" => [/optional or a glob/],
      "app/views/items/any.schema.yaml" => [%r{/any has no method}],
      "app/views/items/some.schema.yaml" => [/optional or a glob/]
    )
  end

  it "leaves out view paths outside the root" do
    create_schemas("../engine/app/views/items/show.schema.yaml")
    exporter = export(view_paths: [@root.join("../engine/app/views").expand_path]) { resources :items }

    expect(exporter.as_json["routes"]).to eq({})
    expect(exporter.skipped).to be_empty
  end
end
