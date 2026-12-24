# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- `skills/action-controller-open-api`: an agent skill for setting up the gem and the TypeScript package in a Rails project
- `action_controller_openapi:routes` writes each schema file's path and method to `config/openapi_routes.json`, so that the TypeScript client can be called as `fromOperation(usersShow)` (prototype)
- `packages/content-mapper`: a TypeScript 7.1 content mapper that types imports of `.schema.yaml`, `.schema.yml` and `.schema.jsonc` files, with a typed `fetch` client (not on npm yet)
- `.schema.jsonc` schema files (JSON with comments and trailing commas), so TypeScript content mappers such as json-schema-content-mapper can read them; `.schema.json` still takes precedence
- Initial gem structure
- Basic Rails integration via Railtie

### Changed
- When response validation fails, the response that the action rendered is discarded and its status set to 500 before `ResponseValidationError` is raised. A `rescue_from` handler that does not render, which used to send the original response, now sends an empty 500

### Fixed
- Edited, added and removed schema files take effect without restarting the server where code reloading is enabled. They were cached for the life of the process
- Cached schemas are kept apart by view paths, so a controller that changes its view paths per request no longer gets the schema of another request's view paths
- `rescue_from ActionController::OpenApi::ResponseValidationError` handlers can `render`. They raised `AbstractController::DoubleRenderError`, which hid the validation errors
- A request without a Rack input (`rack.input` is nil, as Rack 3 allows) is validated as an empty body. It raised `NoMethodError`
- The README's installation instructions use the `github:` form, since the gem is not on RubyGems
- Unquoted response statuses in YAML schemas (`200:`) are now read as `"200"`. They were read as integers, so those responses were never validated; mismatches this hid may now raise `ResponseValidationError`

## [0.1.0] - 2026-02-21

### Added
- Initial release
