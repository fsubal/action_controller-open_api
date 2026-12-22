# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- `action_controller_openapi:routes` writes each schema file's path and method to `config/openapi_routes.json`, so that the TypeScript client can be called as `fromOperation(usersShow)` (prototype)
- `packages/content-mapper`: a TypeScript 7.1 content mapper that types imports of `.schema.yaml`, `.schema.yml` and `.schema.jsonc` files, with a typed `fetch` client (not on npm yet)
- `.schema.jsonc` schema files (JSON with comments and trailing commas), so TypeScript content mappers such as json-schema-content-mapper can read them; `.schema.json` still takes precedence
- Initial gem structure
- Basic Rails integration via Railtie

### Fixed
- Unquoted response statuses in YAML schemas (`200:`) are now read as `"200"`. They were read as integers, so those responses were never validated; mismatches this hid may now raise `ResponseValidationError`

## [0.1.0] - 2026-02-21

### Added
- Initial release
