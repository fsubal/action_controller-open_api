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

  it "maps each schema file to the route of its action, in order of name" do
    create_schemas("app/views/items/_show.schema.yaml", "app/views/items/_create.schema.jsonc", "app/views/admin/items/_update.schema.yml")
    exporter = export do
      resources :items
      namespace(:admin) { resources :items }
    end

    expect(exporter.as_json.to_a).to eq [
      ["app/views/admin/items/_update.schema.yml", { "path" => "/admin/items/{id}", "method" => "PATCH" }],
      ["app/views/items/_create.schema.jsonc", { "path" => "/items", "method" => "POST" }],
      ["app/views/items/_show.schema.yaml", { "path" => "/items/{id}", "method" => "GET" }]
    ]
    expect(exporter.skipped).to be_empty
    expect(JSON.parse(exporter.to_json)).to eq exporter.as_json
  end

  it "skips the files whose route a client could not call, with the reason" do
    create_schemas(*%w[orphan optional glob multiple any].map { |name| "app/views/items/_#{name}.schema.yaml" })
    exporter = export do
      get "(/:locale)/optional", to: "items#optional"
      get "/files/*rest", to: "items#glob"
      match "/multiple", to: "items#multiple", via: [:get, :post]
      match "/any", to: "items#any", via: :all
    end

    expect(exporter.as_json).to eq({})
    expect(exporter.skipped).to match(
      "app/views/items/_orphan.schema.yaml" => /no route.*items#orphan/,
      "app/views/items/_optional.schema.yaml" => /optional or a glob/,
      "app/views/items/_glob.schema.yaml" => /optional or a glob/,
      "app/views/items/_multiple.schema.yaml" => /not a single supported method/,
      "app/views/items/_any.schema.yaml" => /no route/
    )
  end

  it "leaves out view paths outside the root" do
    create_schemas("../engine/app/views/items/_show.schema.yaml")
    exporter = export(view_paths: [@root.join("../engine/app/views").expand_path]) { resources :items }

    expect(exporter.as_json).to eq({})
    expect(exporter.skipped).to be_empty
  end
end
