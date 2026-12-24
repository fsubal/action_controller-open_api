# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- `validate_request_by_openapi_schema!` (for `before_action`) and `validate_response_by_openapi_schema!` (for `after_action`) validate one side only, e.g. only requests in production. `validate_by_openapi_schema!` still does both
- `skills/action-controller-open-api`: an agent skill for setting up the gem and the TypeScript package in a Rails project
- `action_controller_openapi:routes` writes each schema file's path and method to `config/openapi_routes.json`, so that the TypeScript client can be called as `fromOperation(usersShow)` (prototype)
- `packages/content-mapper`: a TypeScript 7.1 content mapper that types imports of `.schema.yaml`, `.schema.yml` and `.schema.jsonc` files, with a typed `fetch` client (not on npm yet)
- `.schema.jsonc` schema files (JSON with comments and trailing commas), so TypeScript content mappers such as json-schema-content-mapper can read them; `.schema.json` still takes precedence
- Initial gem structure
- Basic Rails integration via Railtie

### Changed
- A response whose status the schema doesn't declare raises `ResponseValidationError`, and fails the test helper and `conform_to_openapi_schema`. It passed unchecked. 304, and a non-JSON response that the client requested, still pass; the test helper allows only the 304
- `openapi_params` no longer includes path parameters, so `item.update!(openapi_params)` doesn't assign `id`. Read them from `params`
- Schema files are named `show.schema.yaml`, without the leading underscore. A file still named `_show.schema.yaml` is ignored, with a warning. After renaming, run `bin/rails action_controller_openapi:routes` again and change the TypeScript imports
- Schemas are OpenAPI 3.1 throughout. The generated document says `3.1.0` instead of `3.0.3`, and the TypeScript package ignores `nullable`, as validation already did. Write `type: [string, "null"]` instead
- When response validation fails, the response that the action rendered is discarded and its status set to 500 before `ResponseValidationError` is raised. A `rescue_from` handler that does not render, which used to send the original response, now sends an empty 500
- The document page and `precompile`'s HTML load Redoc 2.5.4 from the jsDelivr CDN, with an integrity hash. `config.redoc_js_source` takes a URL or path, and `config.redoc_js_integrity` its hash; `:vendored` and `:cdn` are gone, as is the copy of Redoc in the gem. `:cdn` had stopped working, since it loaded the latest Redoc, now 3

### Fixed
- The HTML page of an action that serves both HTML and JSON through `respond_to` no longer raises `ResponseValidationError`. `validate_by_openapi_schema!` skips a non-JSON response if the schema's `content` declares its media type or the client requested it. Other non-JSON responses still raise, and the test helper accepts declared media types only
- A request body is validated according to its media type when the schema declares several. A multipart body was parsed as JSON if `application/json` was declared too. A form in an undeclared media type raises `RequestValidationError` that names the type; depending on the Rack version it was validated as `{}`, so it passed if the schema required nothing
- Edited, added and removed schema files take effect without restarting the server where code reloading is enabled. They were cached for the life of the process
- Cached schemas are kept apart by view paths, so a controller that changes its view paths per request no longer gets the schema of another request's view paths
- `rescue_from ActionController::OpenApi::ResponseValidationError` handlers can `render`. They raised `AbstractController::DoubleRenderError`, which hid the validation errors
- A request without a Rack input (`rack.input` is nil, as Rack 3 allows) is validated as an empty body. It raised `NoMethodError`
- The README's installation instructions use the `github:` form, since the gem is not on RubyGems
- Unquoted response statuses in YAML schemas (`200:`) are now read as `"200"`. They were read as integers, so those responses were never validated; mismatches this hid may now raise `ResponseValidationError`
- The RSpec matcher `conform_to_openapi_schema` works. It always failed with "uninitialized constant TestHelper". Errors other than a schema mismatch are now raised instead of being reported as a failed match
- `action_controller/open_api/rspec` also loads `assert_response_conforms_to_openapi_schema`, which was missing from the module it includes in request specs

## [0.1.0] - 2026-02-21

### Added
- Initial release
