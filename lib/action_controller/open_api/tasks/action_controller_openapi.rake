namespace :action_controller_openapi do
  namespace :schema do
    desc "Compare the schemas that name a model (x-model: User) with its table, and fail e.g. where a column can be null and its property can't"
    task check: :environment do
      check = ActionController::OpenApi::ModelCheck.new(
        root: Rails.root,
        view_paths: ActionController::Base.view_paths.map(&:to_path)
      )
      [*check.errors, *check.warnings].each { |issue| warn issue }

      if check.any?
        summary = "Errors: #{check.errors.size}, warnings: #{check.warnings.size}. " \
                  "Properties compared with a column: #{check.checked_count}, not checked: #{check.unchecked_count}"
        check.errors.any? ? abort(summary) : puts(summary)
      else
        puts "Nothing to check: no schema that an action uses has x-model"
      end
    end

    desc "Extract response JSON Schema from a schema file (e.g. action_controller_openapi:schema:response[items/show] or [items/show,200])"
    task :response, [:action_path, :status] => :environment do |_t, args|
      action_path = args[:action_path]
      abort "Usage: rake action_controller_openapi:schema:response[controller/action] or [controller/action,STATUS]" unless action_path

      parts = action_path.split("/")
      action_name = parts.pop
      controller_path = parts.join("/")

      view_paths = ActionController::Base.view_paths.map(&:to_path)
      resolver = ActionController::OpenApi::SchemaResolver.new
      schema = resolver.resolve(controller_path, action_name, view_paths)
      abort "No schema found for #{controller_path}/#{action_name}" unless schema

      responses = schema["responses"]
      abort "No responses defined in schema for #{controller_path}/#{action_name}" unless responses

      status = args[:status] || responses.keys.first
      response_schema = responses[status]
      abort "No response defined for status #{status}" unless response_schema

      json_schema = ActionController::OpenApi::MediaType.json_schema(response_schema["content"] || {})
      abort "No application/json schema defined for status #{status}" unless json_schema

      $stdout.puts JSON.pretty_generate(ActionController::OpenApi::Definitions.bundle(json_schema, schema["$defs"] || {}))
    end

    desc "Extract requestBody JSON Schema from a schema file (e.g. action_controller_openapi:schema:request_body[items/create])"
    task :request_body, [:action_path] => :environment do |_t, args|
      action_path = args[:action_path]
      abort "Usage: rake action_controller_openapi:schema:request_body[controller/action]" unless action_path

      parts = action_path.split("/")
      action_name = parts.pop
      controller_path = parts.join("/")

      view_paths = ActionController::Base.view_paths.map(&:to_path)
      resolver = ActionController::OpenApi::SchemaResolver.new
      schema = resolver.resolve(controller_path, action_name, view_paths)
      abort "No schema found for #{controller_path}/#{action_name}" unless schema

      json_schema = ActionController::OpenApi::MediaType.json_schema(schema.dig("requestBody", "content") || {})
      abort "No requestBody application/json schema defined for #{controller_path}/#{action_name}" unless json_schema

      $stdout.puts JSON.pretty_generate(ActionController::OpenApi::Definitions.bundle(json_schema, schema["$defs"] || {}))
    end
  end

  desc "Inspect the full OpenAPI Operation for a controller action (e.g. action_controller_openapi:operation[items/show])"
  task :operation, [:action_path] => :environment do |_t, args|
    action_path = args[:action_path]
    abort "Usage: rake action_controller_openapi:operation[controller/action]" unless action_path

    parts = action_path.split("/")
    action_name = parts.pop
    controller_path = parts.join("/")

    view_paths = ActionController::Base.view_paths.map(&:to_path)
    resolver = ActionController::OpenApi::SchemaResolver.new
    schema = resolver.resolve(controller_path, action_name, view_paths)
    abort "No schema found for #{controller_path}/#{action_name}" unless schema

    route = ActionController::OpenApi::RouteInspector.new.find_route(controller_path, action_name)
    abort "No route found for #{controller_path}##{action_name}" unless route

    operation = {
      route[:path] => {
        route[:method] => schema
      }
    }

    $stdout.puts JSON.pretty_generate(operation)
  end

  warn_skipped = lambda do |skipped|
    skipped.each do |file, reasons|
      reasons.each { |reason| warn "[action_controller-open_api] Skipped a route of #{file}: #{reason}" }
    end
  end

  # The document that DOCUMENT names, where the application defines several.
  find_document = lambda do
    configuration = ActionController::OpenApi.configuration
    begin
      document = configuration.find_document(ENV["DOCUMENT"].presence)
    rescue ActionController::OpenApi::DocumentError => e
      abort e.message
    end

    if document.name
      finder = ActionController::OpenApi::SchemaFinder.new(ActionController::Base.view_paths.map(&:to_path))
      left_out = finder.find_all - finder.find_all(controllers: configuration.documents.flat_map(&:controllers))
      left_out.each { |entry| warn "[action_controller-open_api] #{entry[:path]} is in no document" }
    end
    document
  end

  route_exporter = lambda do
    exporter = ActionController::OpenApi::RouteExporter.new(
      root: Rails.root,
      view_paths: ActionController::Base.view_paths.map(&:to_path)
    )
    warn_skipped.call(exporter.skipped)
    exporter
  end

  desc "Write the paths and methods of every schema file to config/openapi_routes.json, for the TypeScript content mapper"
  task routes: :environment do
    path = Rails.root.join(ActionController::OpenApi::RouteExporter::FILE)
    File.write(path, route_exporter.call.to_json)
    puts "Written: #{path}"
  end

  namespace :routes do
    desc "Fail if config/openapi_routes.json is out of date, without writing it"
    task check: :environment do
      path = Rails.root.join(ActionController::OpenApi::RouteExporter::FILE)
      differences = route_exporter.call.differences(path.exist? ? path.read : nil)
      if differences.any?
        abort "#{path} is out of date:\n#{differences.map { |line| "  #{line}\n" }.join}" \
              "Run `bin/rails action_controller_openapi:routes` and commit the file."
      end

      puts "Up to date: #{path}"
    end
  end

  desc "Write the schema files, their routes and the document to a directory (default: tmp/openapi) for a frontend in " \
       "another repository. NPM_PACKAGE_NAME and NPM_PACKAGE_VERSION make it an npm package, and DOCUMENT names one of several documents"
  task :export, [:directory] => :environment do |_t, args|
    npm_package = { "name" => ENV["NPM_PACKAGE_NAME"].presence, "version" => ENV["NPM_PACKAGE_VERSION"].presence }
    abort "Set both NPM_PACKAGE_NAME and NPM_PACKAGE_VERSION, or neither" if npm_package.values.one?

    document = find_document.call

    export = ActionController::OpenApi::SchemaExport.new(
      root: Rails.root,
      view_paths: ActionController::Base.view_paths.map(&:to_path),
      document: document,
      npm_package: (npm_package if npm_package.values.all?)
    )
    warn_skipped.call(export.skipped)

    directory = Rails.root.join(args[:directory].presence || "tmp/openapi").cleanpath
    begin
      export.write(directory)
    rescue ActionController::OpenApi::SchemaExport::DirectoryNotEmptyError => e
      abort e.message
    end
    puts "Written: #{directory}"

    if directory.to_s.start_with?("#{Rails.public_path}/")
      warn "[action_controller-open_api] Rails serves what is in #{Rails.public_path}, so the schemas are public if this is deployed"
    end
  end

  desc "Precompile OpenAPI document and Redoc HTML to public/openapi/, or to public/openapi/NAME/ with DOCUMENT=NAME"
  task precompile: :environment do
    require "fileutils"

    document = find_document.call
    served_at = ["/openapi", document.name].compact.join("/")
    output_dir = Rails.root.join("public#{served_at}")
    FileUtils.mkdir_p(output_dir)

    view_paths = ActionController::Base.view_paths.map(&:to_path)
    builder = ActionController::OpenApi::DocumentBuilder.new(
      view_paths: view_paths,
      info: document.info,
      security_schemes: document.security_schemes,
      controllers: document.controllers
    )

    doc = builder.as_json
    json_string = JSON.pretty_generate(doc)

    json_path = output_dir.join("openapi.json")
    File.write(json_path, json_string)
    puts "Written: #{json_path}"

    html_path = output_dir.join("index.html")
    File.write(html_path, ActionController::OpenApi::StaticPage.new(json_string).to_html)
    puts "Written: #{html_path}"

    if ActionController::OpenApi::RouteInspector.new.document_page_at?(served_at)
      warn "[action_controller-open_api] These files are now served at #{served_at} instead of the mounted " \
           "DocumentPage::Engine, and don't follow later edits. Delete public#{served_at} to see the engine again"
    end
  end
end
