namespace :action_controller_openapi do
  namespace :schema do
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

  route_exporter = lambda do
    exporter = ActionController::OpenApi::RouteExporter.new(
      root: Rails.root,
      view_paths: ActionController::Base.view_paths.map(&:to_path)
    )
    exporter.skipped.each do |file, reasons|
      reasons.each { |reason| warn "[action_controller-open_api] Skipped a route of #{file}: #{reason}" }
    end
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

  desc "Precompile OpenAPI document and Redoc HTML to public/openapi/"
  task precompile: :environment do
    require "fileutils"

    output_dir = Rails.root.join("public", "openapi")
    FileUtils.mkdir_p(output_dir)

    view_paths = ActionController::Base.view_paths.map(&:to_path)
    builder = ActionController::OpenApi::DocumentBuilder.new(
      view_paths: view_paths,
      info: ActionController::OpenApi.configuration.info,
      security_schemes: ActionController::OpenApi.configuration.security_schemes
    )

    doc = builder.as_json
    json_string = JSON.pretty_generate(doc)

    json_path = output_dir.join("openapi.json")
    File.write(json_path, json_string)
    puts "Written: #{json_path}"

    # `import` can't check the integrity hash, so it waits for the `<script>` that
    # does: `load` fires only if the hash matches, and `import` then reuses that module.
    html = <<~HTML
      <!DOCTYPE html>
      <html>
      <head>
        <title>API Documentation</title>
        <meta charset="utf-8"/>
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
          body { margin: 0; padding: 0; }
        </style>
      </head>
      <body>
        <redoc></redoc>
        #{ActionController::OpenApi.configuration.redoc_script_tag}
        <script>
          var spec = #{ERB::Util.json_escape(json_string)};
          document.getElementById('redoc-js').addEventListener('load', function () {
            import(this.src).then(function (redoc) {
              redoc.init(spec, { disableTelemetry: true }, document.querySelector('redoc'));
            });
          });
        </script>
      </body>
      </html>
    HTML

    html_path = output_dir.join("index.html")
    File.write(html_path, html)
    puts "Written: #{html_path}"

    if ActionController::OpenApi::RouteInspector.new.document_page_at?("/openapi")
      warn "[action_controller-open_api] These files are now served at /openapi instead of the mounted " \
           "DocumentPage::Engine, and don't follow later edits. Delete public/openapi to see the engine again"
    end
  end
end
