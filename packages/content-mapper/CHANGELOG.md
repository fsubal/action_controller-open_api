# Changelog

The notable changes to the npm package `action-controller-open-api`. The gem has [its own](https://github.com/fsubal/action_controller-open_api/blob/main/CHANGELOG.md), and versions of its own.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/). Until 1.0.0, a new minor version may have breaking changes, which are marked, and a patch version has none.

## [Unreleased]

### Added

- This changelog, also in the package. That of the gem had these changes before

## [0.4.0] - 2026-12-31

### Added

- The responses in `_responses.schema.yaml`, `.yml` or `.jsonc` are those of every operation in its directory and below. An operation's own come first. This needs version 0.5.0 or later of the gem

### Changed

- **Breaking:** A schema file named `_responses` can't be a partial. Rename a partial of that name

## [0.3.0] - 2026-12-26

### Added

- A module exports the `examples` of its schema file, typed, for tests. `tsc` reports one that doesn't fit its schema, so existing examples may give new errors

## [0.2.0] - 2026-12-25

### Added

- Partials: a schema in a file with a leading underscore, such as `_user.schema.yaml`, which other schema files refer to with `$ref: "./_user.schema.yaml"`. This needs version 0.2.0 or later of the gem

## [0.1.0] - 2026-12-24

The first release: a content mapper for TypeScript 7.1 that types imports of `.schema.yaml`, `.schema.yml` and `.schema.jsonc` files, and a typed `fetch` client.
