# Architecture

This document explains how `action_controller-open_api` is organized and how its components work together. If you are looking to install and use the gem, start with [README.md](README.md).

## Core Idea

Instead of maintaining a single large OpenAPI file separate from your application, each controller action has its own small **OpenAPI 3.1 Operation Object** schema file placed right next to its view templates:

```text
app/views/items/
  show.json.jbuilder     # view template
  show.schema.json       # OpenAPI Operation Object (no path or HTTP method)
```

Because Rails already knows which URL path and HTTP method map to each `controller#action`, schema files omit `paths` and HTTP verbs. The gem combines the schema files with Rails routing information whenever it builds a full OpenAPI document or exports route mappings.

## Runtime Flow

`Railtie` automatically includes `ControllerMethods` into every ActionController when Rails loads (no manual `include` is required). It also configures schema caching based on Rails' code-reloading setting.

When a controller enables `around_action :validate_by_openapi_schema!` (or uses `before_action :validate_request_by_openapi_schema!` / `after_action :validate_response_by_openapi_schema!` separately), a request flows like this:

```text
Incoming request
  │
  ▼
ControllerMethods#validate_by_openapi_schema!
  │
  ├─► SchemaResolver ──► SchemaFinder ──► SchemaFile.parse
  │     (finds & caches <action>.schema.{json,jsonc,yaml,yml})
  │
  ├─► RequestValidator#validate!(request)
  │     (coerces string inputs via ParameterCoercion and validates
  │      parameters & requestBody against JSON Schema 2020-12;
  │      raises RequestValidationError on failure)
  │
  ├─► yield  (runs controller action; action may call `openapi_body_params` or
  │           `openapi_query_params`, which delegate to ActionParameter)
  │
  └─► ResponseValidator#validate!(response, requested_formats:)
        (checks declared status & body against JSON Schema 2020-12;
         on failure, discards rendered response, sets status 500,
         and raises ResponseValidationError)
```

If no schema file exists for the current action, validation is skipped. Calling `openapi_body_params` or `openapi_query_params` without a schema file raises `MissingSchemaError`.

## Module Overview

All gem code lives under `lib/action_controller/open_api/`:

| File | Responsibility |
| --- | --- |
| `railtie.rb` | Hooks into Rails on boot, includes `ControllerMethods`, configures schema caching from `app.config.cache_classes`, maps `RequestValidationError` to `400` in `config.action_dispatch.rescue_responses`, and loads rake tasks. |
| `controller_methods.rb` | Provides `validate_by_openapi_schema!`, `validate_request_by_openapi_schema!`, `validate_response_by_openapi_schema!`, `openapi_schema`, `openapi_body_params`, and `openapi_query_params`. Discards the rendered response before re-raising `ResponseValidationError`. |
| `schema_file.rb` | Defines supported extensions and precedence (`.schema.json` > `.schema.jsonc` > `.schema.yaml` > `.schema.yml`) and parses files, wrapping parse errors in `InvalidSchemaFileError`. |
| `schema_file/jsonc.rb` | Strips `//` and `/* */` comments and trailing commas from `.schema.jsonc` before passing the text to `JSON.parse`. |
| `schema_finder.rb` | Searches controller `view_paths` for a single action's schema (`#find`) or all schema files (`#find_all`). Ignores legacy `_<action>.schema.*` files and warns once per process per file. |
| `schema_resolver.rb` | Wraps `SchemaFinder` and `SchemaFile` with optional caching keyed by controller path, action name, and view paths. |
| `media_type.rb` | Matches a request or response media type against an OpenAPI `content` object (exact match first, then narrowest wildcard range such as `text/*` before `*/*`; handles `+json` subtypes and form types). |
| `definitions.rb` | Resolves local `#/$defs/<name>` references (including percent-encoded names and JSON Pointer escapes), identifies where references can appear (skipping literal data like `const`/`enum`/`default`/`example`), and bundles required `$defs` into standalone schemas. |
| `request_body.rb` | Reads the values of a request body for both `RequestValidator` and `openapi_body_params`. JSON is parsed from the raw body, since Rails adds the copy of `wrap_parameters` to `request_parameters`, moves an array to `_json`, and doesn't parse most `+json` types. |
| `common_responses.rb` | Finds and reads `_responses.schema.*`, the responses for all operations in a directory and below, and tells which of them an operation lacks. |
| `subschemas.rb` | Walks the schemas of an operation, or below another schema, each with its JSON Pointer. It follows only the keywords that hold schemas, so extensions such as `x-ui` and data such as `default` are left alone. |
| `applicable_schemas.rb` | Recursively collects schemas that apply to the same value by following `$ref`, `allOf`, `anyOf`, and `oneOf`. |
| `parameter_coercion.rb` | Coerces string values from URLs, headers, and forms into the `integer`, `number`, `boolean`, or `array` types required by the schema (leaving invalid strings intact for validation to reject). |
| `schema_validator.rb` | Validates one value via `json_schemer` for both validators, and turns its errors into the entries of `validation_errors` (`error`, `pointer`, `type`). |
| `request_validator.rb` | Validates `query`, `path`, `header`, and `cookie` parameters and the request body against JSON Schema 2020-12 via `json_schemer`. |
| `response_validator.rb` | Verifies the response status (exact code, wildcard like `4XX`, or `default`) and validates JSON response bodies against JSON Schema 2020-12 via `json_schemer`. |
| `action_parameter.rb` | Keeps what an action's `requestBody` properties and `query` parameters declare of the request's values, as permitted `ActionController::Parameters`. |
| `route_inspector.rb` | Finds the routes of an action in `Rails.application.routes.routes`, converts `:id` segments to `{id}`, and checks whether `DocumentPage::Engine` is mounted at a path. |
| `route_exporter.rb` | Pairs every application schema file with its routes and writes `config/openapi_routes.json` for the TypeScript content mapper. |
| `component_schemas.rb` | Gathers `$defs` from all schema files into `components/schemas`, deduplicating identical schemas, qualifying conflicts with the action name, sanitizing component names, and updating `$ref` and `discriminator.mapping` targets. |
| `document.rb` | One of several documents, as `config.document` defines it: a name, the controllers it is limited to, `info`, and `security_schemes`. |
| `document_builder.rb` | Assembles schema files, routes, `info`, and `security_schemes` into an OpenAPI `3.1.0` document. |
| `static_page.rb` | Renders Redoc with the document embedded as one HTML file, for `precompile` and `export`. |
| `schema_export.rb` | Writes the schema files, `config/openapi_routes.json`, `openapi.json`, `index.html`, and optionally a `package.json` to one directory for a frontend in another repository. |
| `schema_check.rb` / `schema_check/report.rb` | Finds mistakes in the schema files, against the routes and in the generated files, and prints them as text or JSON, for `check`. |
| `errors.rb` | Defines `Error`, `RequestValidationError`, `ResponseValidationError`, `MissingSchemaError`, and `InvalidSchemaFileError`. |
| `test_helper.rb` / `test_helper/assertion.rb` | Implements `assert_response_conforms_to_openapi_schema` for Minitest and RSpec. |
| `rspec.rb` | Defines the `conform_to_openapi_schema` RSpec matcher and includes `TestHelper` in `type: :request` specs. |
| `document_page/` | Mountable Rails Engine (`ActionController::OpenApi::DocumentPage::Engine`) serving `openapi.json` and the Redoc UI page. |
| `tasks/action_controller_openapi.rake` | Defines `check`, `precompile`, `export`, `routes`, `routes:check`, `operation`, `schema:response`, and `schema:request_body` rake tasks. |

## Key Design Decisions

### OpenAPI 3.1 and JSON Schema 2020-12

`SchemaValidator` calls `JSONSchemer.schema(schema, meta_schema: JSONSchemer.draft202012, regexp_resolver: "ecma")` explicitly so that an application's global `JSONSchemer.configure` settings cannot accidentally switch the schema dialect. With `"ecma"`, `^` and `$` in a `pattern` are the ends of the string, not of a line. `PartialSchemas` refuses a pattern that isn't a JavaScript one when it loads the file, so that the error can name the file. `DocumentBuilder` outputs `"openapi": "3.1.0"`.

### Schema File Naming, Formats, and TypeScript Parity

Schema files sit beside view templates as `<action>.schema.{json,jsonc,yaml,yml}` with no leading underscore (legacy `_<action>` files are skipped with a single warning per process). Extensions are checked in order: `.schema.json`, `.schema.jsonc`, `.schema.yaml`, `.schema.yml`.

- `.schema.jsonc` exists because TypeScript content mappers cannot claim `.json` files. Using `.jsonc` (or YAML) lets both Ruby and TypeScript import the exact same file.
- `SchemaFile::JSONC` replaces comments with spaces rather than removing them outright so `JSON.parse` error positions still match the original file.
- `SchemaFile.parse_yaml` parses the YAML AST first and double-quotes unquoted mapping keys (except merge keys `<<`) before calling `YAML.safe_load(..., permitted_classes: [Symbol])`. That prevents YAML 1.1 from turning status keys like `200:` into integers or property names like `no:` / `on:` into booleans.
- Both the Ruby gem tests and the TypeScript package tests run against the shared fixtures in `spec/fixtures/schema_files/` to keep parsing behavior identical.

### Schema Caching and View Paths

`Railtie` initializes `SchemaResolver` with `cache: app.config.cache_classes` (in Rails 7.1+, `config.enable_reloading = true` sets `cache_classes` to `false`).

- When caching is off (typical in `development`), edited, added, and removed schema files take effect on the next request without restarting the server.
- When caching is on, results—including `nil` when no file exists—are cached per `[controller_path, action_name, view_paths]` so controllers that call `prepend_view_path` dynamically do not leak schemas across requests.

### Media Types, Statuses, and Coercion

- **Requests (`RequestValidator`):** A missing request body passes unless `requestBody.required` is `true` (for form media types, `content_length` is also checked because Rails may have already consumed `request.body`). If a media type is declared in `content`, JSON (including `+json`) and form bodies are validated against their schema; other declared types are skipped. Undeclared media types are **not** skipped, so a client cannot bypass validation by changing `Content-Type`: JSON is checked against the declared JSON schema (or else the form schema), and any other type, or none, is refused. It is not read as JSON, because a browser sends `text/plain` or an untyped body across origins without a CORS preflight.
- **String coercion (`ParameterCoercion`):** Because URLs, headers, and forms only carry strings, values are coerced to `integer`, `number`, `boolean`, or `array` according to the schema (following `$ref`, `allOf`, `anyOf`, `oneOf`, `const`, and `enum`). Invalid strings (including `0x1A`, `1_000`, `"1"`/`"0"` for booleans, or values disallowed by a string branch) are left unchanged for `json_schemer` to reject.
- **Responses (`ResponseValidator`):** Undeclared statuses raise `ResponseValidationError`, except for `304`, a non-JSON response matching `request.formats`, or a bodyless response when a non-JSON page was requested. Wildcard `*/*` (the default of `fetch`) does **not** count as explicitly requesting HTML.
- **Tests (`TestHelper::Assertion`):** Calls `ResponseValidator#validate!(response)` without `requested_formats`, so tests fail on every undeclared status (except `304`) and every undeclared media type regardless of `Accept`.

### Discarding Responses on Validation Failure

Because response validation runs **after** the action has rendered, a `rescue_from ResponseValidationError` handler calling `render` would otherwise raise `AbstractController::DoubleRenderError` and hide the validation error.

When `ResponseValidationError` is raised and the response is not already committed (for example, by `ActionController::Live`), `ControllerMethods#discard_rendered_response` resets the response body (including `@_response_body`), removes `Content-Type` and `Location`, and sets the status to `500`. A `rescue_from` handler can then render cleanly, and a handler that renders nothing returns an empty `500` rather than leaking the invalid response with a `200` status.

### Strong Parameters (`ActionParameter`)

`ActionParameter#permit_body` picks the `requestBody` schema matching the request's media type (falling back to JSON, then form), and `#permit_query` takes the `query` parameters. The two are kept apart because only the body holds attributes to assign (`item.update!(openapi_body_params)`).

`openapi_body_params` and `openapi_query_params` pass them `request.request_parameters` and `request.query_parameters` rather than `params`, where Rails merges path, query, and body: a path `id` would otherwise replace the `id` that a body schema declares. There is no counterpart for `path` parameters, which are read one at a time (`params[:id]`).

`ActionParameter` does not build a list for Rails' `permit` (or `expect`), which can express neither arrays of arrays, nor arrays of free-form objects, nor schemas that refer to themselves. It walks the values along with the schema, copies what is declared, and calls `permit!` on the copy. The values end the recursion, so a recursive schema needs no special case. At each level `ApplicableSchemas` combines `$ref`, `allOf`, `anyOf`, and `oneOf`:

- Hashes are kept where the schema has `type: object` or `properties`, with the declared properties only. Free-form objects (no `properties`, or with `additionalProperties`) keep every key.
- Arrays are kept where the schema has `type: array`, and each item is filtered by `items`.
- Scalars are kept unless the schema allows only objects or arrays. As in `permit`, only the classes in `PERMITTED_SCALAR_TYPES` count, and `written_on(1i)` counts as `written_on`.

This does not rely on validation, which an action may not use. Values are not checked against the declared scalar type or converted. Dropped keys are logged or raise, by `action_on_unpermitted_parameters`, as with `permit`.

### Document Generation, Redoc, and Route Export

`DocumentBuilder` combines every schema file from `SchemaFinder#find_all` with its route from `RouteInspector`:

- All operation fields are preserved, with `operationId` defaulting to the controller path and action joined by underscores, `api_v1_items_show` (adding `_<method>` when one route serves multiple HTTP methods), and `tags` to `["<controller_path>"]`. Code generators name methods after the first and classes after the second. An underscore is the only separator that all of those tried make camel case of; `#` and `.` are dropped or spelled out.
- Optional route segments like `(/:locale)/items` are stripped unless the schema declares their path parameter, and glob segments like `*path` become `{path}`.
- Query array parameters are renamed to `name[]`, and query object parameters receive `"style": "deepObject"` and `"explode": true` (unless another `style` or `"explode": false` is already set).
- `ComponentSchemas` moves all `$defs` to `components/schemas`, reusing identical definitions (comparing the definition and everything it transitively references), qualifying conflicting definitions with the action name (e.g. `items_show_User`), sanitizing names to `[A-Za-z0-9._-]`, and updating both `$ref` and `discriminator.mapping` values.
- `DocumentPage::Engine` serves the live `openapi.json` and Redoc UI page. Redoc JavaScript is loaded via `Configuration#redoc_script_tag`, which defaults to Redoc `3.4.2` on jsDelivr with a pinned SHA-384 SRI hash (no JavaScript bundle is vendored in the gem). Redoc 3 is an ES module that renders the page's `<redoc spec-url>` element by itself. Its telemetry is turned off.
- `bin/rails action_controller_openapi:precompile` writes `public/openapi/openapi.json` and `public/openapi/index.html` (escaping the embedded JSON with `ERB::Util.json_escape`, and calling Redoc's `init` only after the `<script>` with the SRI hash has loaded, since `import` cannot check a hash) and warns if `DocumentPage::Engine` is also mounted at `/openapi`.
- `SchemaExport` (run via `bin/rails action_controller_openapi:export`) copies every schema file inside `Rails.root`, partials included, byte for byte and at its path from the root, which is the key that the content mapper looks up in `config/openapi_routes.json`. It generates the routes and the document rather than copying them. It builds everything before it writes, and raises for a directory that isn't empty instead of deleting what is in it.
- Where `config.document` defines documents, the engine takes the name from the `defaults` of its mount (`request.path_parameters`, never the query) and the two tasks from `DOCUMENT`. `Configuration#find_document` raises `DocumentError` without a known name, rather than falling back to every schema file. `SchemaFinder#find_all(controllers:)` does the limiting, before components are gathered, and `SchemaExport` then copies only the partials that `PartialSchemas.paths` finds.
- `RouteExporter` (run via `bin/rails action_controller_openapi:routes`) writes `{ "version": 1, "routes": { <relative schema path>: [{ "path": ..., "method": ... }] } }`, sorted by schema path, to `config/openapi_routes.json` for the TypeScript content mapper. Each list has every route of the action in the order of `routes.rb`, with one entry per HTTP method (`GET`, `POST`, `PUT`, `PATCH`, `DELETE`) and no `PUT` where `PATCH` has the same path; the mapper takes the one whose `{names}` are the schema's path parameters, and the client refuses an operation that several fit until it is given a path and method. It skips engine views outside `Rails.root`, unrouted actions, and routes with optional or glob segments or without a supported method. `version` changes only when an older mapper would misread the file: mappers ignore unknown keys and refuse other versions. `routes:check` compares the file's content with the application's routes and fails, without writing, where they differ.

### Common Responses

`PartialSchemas#with_common` adds the responses of the nearest `_responses.schema.*` when it loads an operation, so validation, the test helper, the document and the rake tasks all see one operation and know nothing of the file. The content mapper does the same in `common-responses.ts`, and both are tested with `spec/fixtures/common_responses/`.

- Files are not combined over directories. What an operation gets is then in one place, and `{}` turns it off.
- The mapper takes the types from the file's own module, by an `import type`, and reads the file itself only for the statuses. As tsc doesn't know of that, `server.ts`, `vite.ts` and `webpack.ts` name the places where the file may be, as they do for the routes.

### Checking Schema Files

`SchemaCheck` (run via `bin/rails action_controller_openapi:check`) reads every file once, instead of stopping at the first error, and reports a partial's mistakes at the partial, not at each file that refers to it. An error is certainly a mistake; what may be intended is a warning, which doesn't fail the task.

- The JSON Schema meta-schema allows unknown keywords, so a list of the known ones finds `requird` and `nullable`.
- `missing-schema` looks only at controllers that have a schema file or are in a `config.document`. Of all routes, most in an application that also serves pages have no use for one.
- The `id` of a problem is part of the public interface. The message isn't.

## Repository Layout

Beyond the Ruby gem in `lib/`, the repository contains:

- `spec/` — RSpec unit tests (run without booting Rails) plus shared fixtures in `spec/fixtures/schema_files/`.
- `test/dummy/` — A minimal Rails app used for manual testing and integration checks, mounting `DocumentPage::Engine` at `/openapi`.
- `packages/content-mapper/` — Companion TypeScript 7.1 content mapper and typed `fetch` client. See [`packages/content-mapper/README.md`](packages/content-mapper/README.md).
- `skills/action-controller-open-api/` — Setup guide for AI coding agents integrating the gem into Rails projects.
