# AGENTS.md

## Project overview

`action_controller-open_api` is a Rails gem that lets you define OpenAPI operation schemas as `.schema.json` (or `.schema.jsonc` / `.schema.yaml` / `.schema.yml`) files alongside your view templates in `app/views/`, then validates requests and responses against those schemas at runtime.

## Commands

- `bundle exec rspec` — run all tests
- `rake dummy:server` — start the dummy Rails app at `test/dummy/`
- `rake dummy:console` — open a Rails console in the dummy app
- `rake dummy:rails[routes]` — run arbitrary Rails commands in the dummy app
- `bundle exec yard` — build the API documentation in `doc/`, as rubydoc.info does. It leaves out what has `@api private`, so tag new internal classes with it
- `rake redoc:update` — update the default Redoc: its URL, hash, and the documents that name its version. `update-redoc.yml` runs it weekly and opens a pull request; Dependabot updates the rest

## Architecture

```
lib/action_controller/open_api/
├── railtie.rb              # Hooks into Rails; includes ControllerMethods
├── controller_methods.rb   # validate_by_openapi_schema! (around), validate_{request,response}_by_openapi_schema! (before / after)
├── schema_file.rb          # Schema file extensions and parsing (JSON / JSONC / YAML)
├── schema_finder.rb        # Discovers .schema.{json,jsonc,yaml,yml} in view paths
├── partial_schemas.rb      # Turns the partials (_user.schema.yaml) an operation refers to into its $defs
├── schema_resolver.rb      # Parses and caches schema files
├── media_type.rb           # Matches a media type against an OpenAPI content object
├── request_body.rb         # Reads the body's values, for validation and openapi_body_params alike
├── common_responses.rb     # Finds _responses.schema.*, the responses for all operations of a directory
├── subschemas.rb           # Walks the schemas in an operation or a schema, with JSON Pointers
├── applicable_schemas.rb   # Collects what $ref, allOf, anyOf and oneOf say about one value
├── parameter_coercion.rb   # Converts strings of URLs and forms to their schema's types
├── schema_validator.rb     # Validates a value with json_schemer; makes the entries of validation_errors
├── request_validator.rb    # Validates params + request body against schema
├── response_validator.rb   # Validates response body against schema
├── action_parameter.rb     # Keeps what the schema declares of the request's values (used by openapi_body_params / openapi_query_params)
├── route_inspector.rb      # Maps controller#action → OpenAPI path + method
├── route_exporter.rb       # Writes schema file → path + method for the TypeScript client
├── definitions.rb          # Finds the $defs that a schema refers to
├── component_schemas.rb    # Turns the $defs of all files into components/schemas
├── document.rb             # One of several documents (config.document), limited to some controllers
├── document_builder.rb     # Assembles full OpenAPI 3.1 document
├── static_page.rb          # Redoc and the document as one HTML file
├── schema_export.rb        # Writes schema files, routes and document to a directory for another repository
├── schema_check.rb         # Finds mistakes in schema files, routes and generated files (schema_check/report.rb prints them)
├── errors.rb               # RequestValidationError, ResponseValidationError
├── test_helper.rb          # Framework-agnostic test assertion (Minitest + RSpec)
├── rspec.rb                # RSpec matcher wrapper + auto-include for request specs
├── document_page/          # Mountable Rails Engine serving Redoc UI
└── tasks/                  # Rake tasks: check, static document, routes, export
```

Key flow: `ControllerMethods#validate_by_openapi_schema!` resolves the schema via `SchemaResolver` → `SchemaFinder`, then runs `RequestValidator#validate!` before yielding and `ResponseValidator#validate!` after. `validate_request_by_openapi_schema!` and `validate_response_by_openapi_schema!` do one side each.

## TypeScript package

`packages/content-mapper/` is an npm package: a TypeScript content mapper for schema files and a typed `fetch` client. Run `npm ci && npm ci --prefix example`, then `npm test`, in it.

- `src/kit/` is copied from content-mapper-starter; don't edit it
- `test/dummy/config/openapi_routes.json` is generated: run `rake dummy:rails[action_controller_openapi:routes]` after changing the dummy app's routes or schema files
- It must read schema files as `SchemaFile` does. Both sides test against `spec/fixtures/schema_files/`; add a fixture when either changes

## Releases

See [RELEASING.md](RELEASING.md), also for which version a change needs: the README's "Versioning" is a promise to users. Pushing a `gem-v*` or `npm-v*` tag publishes, so push one only when asked to.

## Skill for users of the gem

`skills/action-controller-open-api/` is for people who add the gem to their own project, not for work on this repository. Update it when setup, error messages or limits change.

## Test conventions

- RSpec with `expect` syntax only (monkey patching disabled)
- Specs mirror `lib/` structure under `spec/action_controller/open_api/`
- No Rails boot in specs — tests use plain Ruby doubles and mocks
- Temp directories (`Dir.mktmpdir`) for filesystem-dependent tests (e.g. `SchemaFinder`)
- `.rspec` flags: `--require spec_helper --color --format documentation`

## Schema file convention

Schema files are placed next to view templates, named after the action:

```
app/views/items/
    show.json.jbuilder      # normal view
    show.schema.json        # OpenAPI operation object (without path/method)
```

A file with a leading underscore (`_item.schema.yaml`) is a partial: a schema, which others refer to with `$ref: "./_item.schema.yaml"`. The gem and the content mapper must accept the same references; both test against `spec/fixtures/partial_schemas/`.

`_responses.schema.yaml` is no partial: it holds the responses that every operation in its directory and below has. Both sides test it against `spec/fixtures/common_responses/`.

The path and HTTP method are inferred from Rails routes, so schema files only contain the OpenAPI Operation Object (parameters, requestBody, responses, etc.).

## Dependencies

- **Runtime**: `railties >= 7.0`, `actionpack >= 7.0`, `json_schemer >= 2.0`
- **Dev**: `rake`, `rspec`, `rails`, `puma`
- **Ruby**: `>= 3.1` (gemspec). CI tests Ruby 3.1 to 3.4 with Rails 7.0 to 8.1; `RAILS_VERSION=7.0 bundle update rails` does so locally
- **Toolchain**: `mise` with Ruby 3.3

## Dummy app

`test/dummy/` is a minimal Rails app with an `ItemsController` (index/show/create) and matching schema files. It mounts the OpenAPI document page engine at `/openapi`. Use it for manual testing and integration verification.
