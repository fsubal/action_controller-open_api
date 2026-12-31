# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.0.0] - 2027-01-01

From this version on, the gem promises [what stays the same](https://github.com/fsubal/action_controller-open_api#versioning). An app that works with 0.5.0 needs no changes. From an older version, follow [UPGRADING.md](https://github.com/fsubal/action_controller-open_api/blob/main/UPGRADING.md).

### Added

- [UPGRADING.md](https://github.com/fsubal/action_controller-open_api/blob/main/UPGRADING.md) has the steps from each older version, also from those before 0.1.0
- The README's [Versioning](https://github.com/fsubal/action_controller-open_api#versioning) says what changes only in a new major version, and which changes a minor one may have
- `action_controller_openapi:check` warns with `reserved-name` of partials named `_parameters`, `_headers` or `_securitySchemes`. They still work, but a later version may give these names a meaning of their own, as `_responses` has

### Changed

- The npm package has [a changelog of its own](https://github.com/fsubal/action_controller-open_api/blob/main/packages/content-mapper/CHANGELOG.md)

## [0.5.0] - 2026-12-31

### Added

- `action_controller_openapi:check` looks for mistakes that validation passes over, such as misspelt keywords, path parameters that no route has, files whose name doesn't fit what they hold, and generated files that are out of date. It fails if there are errors, for CI, and `FORMAT=json` prints them for other programs
- `_responses.schema.yaml` declares responses, such as a `400` and a `401`, for every operation in its directory and below. An operation's own come first. The TypeScript package needs version 0.4.0 or later for it

### Changed

- **Breaking:** A schema file named `_responses` holds common responses, and can't be a partial. Rename a partial of that name

## [0.4.0] - 2026-12-31

### Added

- The entries of `validation_errors` have a `"pointer"` to the rejected value, such as `/items/0/name`, and a `"type"`, the JSON Schema keyword that wasn't met, such as `required`. A client can show each at its field, without reading the message

### Changed

- **Breaking:** Several missing properties give an entry of `validation_errors` each, instead of one that lists them. `unsafe_details` still has one for them
- **Breaking:** A request body in a media type that the schema doesn't declare raises `RequestValidationError`, also if it is valid JSON, as does one without a `Content-Type`. It passed as JSON, but Rails doesn't parse it, so `openapi_body_params` was empty. JSON types and forms are validated as before
- **Breaking:** `pattern` and `patternProperties` are JavaScript regular expressions, as OpenAPI says and other tools read them. `^` and `$` matched at every line, so `^[a-z]+$` accepted `"abc\n<script>"`. Patterns that only Ruby has, such as `\A` and `\z`, raise `InvalidSchemaFileError`: write `^` and `$`
- **Breaking:** A `$ref` in place of a whole parameter, `requestBody`, response or media type raises `InvalidSchemaFileError`. Nothing resolved it, so validation skipped that part. The TypeScript package already reported it
- `unsafe_details` of `RequestValidationError` also has json_schemer's errors about parameters. It had only those about the body

### Fixed

- `openapi_body_params` returns an array where the schema declares the body as one. It was empty
- `openapi_body_params` has the values of JSON types that Rails doesn't parse, such as `application/merge-patch+json`. It was empty
- `openapi_body_params` no longer reports the copy that Rails' `wrap_parameters` adds, which raised `UnpermittedParameters` with `action_on_unpermitted_parameters = :raise`

## [0.3.1] - 2026-12-31

### Added

- The API has documentation at https://www.rubydoc.info/gems/action_controller-open_api, with types and examples. Internal classes are left out of it

## [0.3.0] - 2026-12-26

### Added

- `action_controller_openapi:export` writes the schema files, their routes and the document to one directory, for a frontend in another repository. `NPM_PACKAGE_NAME` and `NPM_PACKAGE_VERSION` make it an npm package
- `config.document` defines several documents by their controllers, such as a public and a private API's. A mount of `DocumentPage::Engine` takes one with `defaults: { document: :public }`, and `precompile` and `export` with `DOCUMENT=public`
- The generated document tags each operation with its controller path, unless its schema file has `tags`. Redoc groups its menu by them, and code generators their classes
- The TypeScript content mapper exports the `examples` of a schema file, typed, for tests. `tsc` reports one that doesn't fit its schema, so existing examples may give new errors

### Changed

- **Breaking:** An operation's default `operationId` is `api_v1_items_show` instead of `api/v1/items#show`, from which code generators made names like `apiV1Itemsshow`. To keep an old one, write `operationId` in the schema file
- **Breaking:** For the same reason, the generated document names the component of a partial `users_user` instead of `users.user`, its `Role` `users_user_Role`, and a definition that differs between files `items_show_User` instead of `items.show.User`
- **Breaking:** The entries of `validation_errors` no longer have `"details"`, which held the rejected values and the entire schema, so rendering them doesn't leak those. Read `unsafe_details` of the exception instead of `error["details"]`

## [0.2.0] - 2026-12-25

### Added

- Partials: a schema in a file with a leading underscore, such as `_user.schema.yaml`, which other schema files refer to with `$ref: "./_user.schema.yaml"`. The TypeScript content mapper types them too.

### Changed

- A file with a leading underscore is reported as ignored only if it holds an operation.

## [0.1.0] - 2026-12-24

The first release. What is changed and fixed is so for those who used the gem from GitHub before it.

### Added
- `config.security_schemes` defines the document's `components/securitySchemes`, which an operation's `security` refers to
- `validate_request_by_openapi_schema!` (for `before_action`) and `validate_response_by_openapi_schema!` (for `after_action`) validate one side only, e.g. only requests in production. `validate_by_openapi_schema!` still does both
- `skills/action-controller-open-api`: an agent skill for setting up the gem and the TypeScript package in a Rails project
- `action_controller_openapi:routes` writes each schema file's paths and methods to `config/openapi_routes.json`, so that the TypeScript client can be called as `fromOperation(usersShow)`. `action_controller_openapi:routes:check` fails where that file is out of date
- `packages/content-mapper`: a TypeScript 7.1 content mapper that types imports of `.schema.yaml`, `.schema.yml` and `.schema.jsonc` files, with a typed `fetch` client, on npm as `action-controller-open-api`
- `.schema.jsonc` schema files (JSON with comments and trailing commas), so TypeScript content mappers such as json-schema-content-mapper can read them; `.schema.json` still takes precedence
- Initial gem structure
- Basic Rails integration via Railtie

### Changed
- Ruby 3.1 and Rails 7.0 are the oldest supported, and CI tests them. The gem allowed Ruby 2.7 and Rails 6.0, which were never tested
- A request without a body passes unless `requestBody` has `required: true`, which was ignored: a missing body was validated as `{}`. Add `required: true` where the action needs a body
- An unrescued `RequestValidationError` gives a 400 instead of a 500, through `config.action_dispatch.rescue_responses`. Request specs with `show_exceptions = :rescuable` get that response where the error was raised
- A schema file that can't be read raises `InvalidSchemaFileError`, which names the file, instead of the parser's own error
- A response whose status the schema doesn't declare raises `ResponseValidationError`, and fails the test helper and `conform_to_openapi_schema`. It passed unchecked. 304, and a non-JSON response that the client requested, still pass; the test helper allows only the 304
- `openapi_params` is replaced by `openapi_body_params`, for `item.update!(openapi_body_params)`, and `openapi_query_params`. It mixed the path, the query and the body, so `update!` could assign `id` or fail on a query parameter. Read path parameters from `params`. Both methods read the request itself, so changes that a `before_action` makes to `params` don't show. A value whose shape differs from the schema is dropped, also a hash with index keys (`{"0" => {...}}`, as `fields_for` sends) where the schema declares an array
- Schema files are named `show.schema.yaml`, without the leading underscore. A file still named `_show.schema.yaml` is ignored, with a warning. After renaming, run `bin/rails action_controller_openapi:routes` again and change the TypeScript imports
- Schemas are OpenAPI 3.1 throughout. The generated document says `3.1.0` instead of `3.0.3`, and the TypeScript package ignores `nullable`, as validation already did. Write `type: [string, "null"]` instead
- When response validation fails, the response that the action rendered is discarded and its status set to 500 before `ResponseValidationError` is raised. A `rescue_from` handler that does not render, which used to send the original response, now sends an empty 500
- The document page and `precompile`'s HTML load Redoc 3.4.2 from the jsDelivr CDN, with an integrity hash. Redoc 2 no longer works, as version 3 is an ES module. Redoc's telemetry is turned off. `config.redoc_js_source` takes a URL or path, and `config.redoc_js_integrity` its hash; `:vendored` and `:cdn` are gone, as is the copy of Redoc in the gem. `:cdn` had stopped working, since it loaded the latest Redoc, now 3, as if it were 2

### Fixed
- An object in the query has `style: deepObject` in the document, as Rails reads it (`filter[name]=a`)
- `openapi_body_params` and `openapi_query_params` accept a schema that refers to itself, to any depth. `openapi_params` raised `SystemStackError`
- An array in the query is `ids[]` in the document, as Rails reads it. It was `ids`, so a request sent as documented gave the action one string
- The README's `rescue_from` example no longer sends the refused values and the whole schema to the client
- The TypeScript package resolves a `$ref` with percent-encoded characters, such as `#/$defs/My%20Item`, as the gem does
- The OpenAPI document keeps every field of an operation, such as `deprecated`, `security` and `operationId`. Only seven were copied
- References between `$defs`, and to the `$defs` of a single schema, are no longer broken in the document. Different `$defs` of the same name in two files are both kept, where the last one used to replace the others
- The document has no more invalid paths and methods, such as `(/{locale})/items` and `get|post`. That of a route like `skus/*key` is `/skus/{key}`
- `</script>` in a description no longer breaks the HTML that `precompile` writes, and the task warns if its files hide the mounted engine
- `schema:response` and `schema:request_body` include the `$defs` that the schema refers to, and find `+json` types
- Strings in forms, and in array, object, nullable, `$ref` and `allOf` parameters, are converted to the `integer`, `number` or `boolean` their schema asks for. They were always refused. `0x1A` and `1_000` are no longer accepted as numbers
- Arrays of uploaded files are accepted
- Bodies declared as `application/x-www-form-urlencoded`, as a `+json` type or as `application/json; charset=utf-8` are validated against their schema. They passed unchecked
- `openapi_body_params` and `openapi_query_params` keep what `openapi_params` dropped: array and object query parameters, free-form objects, arrays of them, arrays of arrays, null for an array or object, properties in `allOf`, `anyOf` and `oneOf`, and bodies declared as urlencoded or `+json`. With several body schemas, `openapi_body_params` takes the one for the request's media type
- Unquoted YAML keys such as `no:` and `on:` are strings, in the gem and in TypeScript. They were booleans, so such a property was never validated
- The HTML page of an action that serves both HTML and JSON through `respond_to` no longer raises `ResponseValidationError`. `validate_by_openapi_schema!` skips a non-JSON response if the schema's `content` declares its media type or the client requested it. Other non-JSON responses still raise, and the test helper accepts declared media types only
- A request body is validated according to its media type when the schema declares several. A multipart body was parsed as JSON if `application/json` was declared too. A form in an undeclared media type raises `RequestValidationError` that names the type; depending on the Rack version it was validated as `{}`, so it passed if the schema required nothing
- Edited, added and removed schema files take effect without restarting the server where code reloading is enabled. They were cached for the life of the process
- Cached schemas are kept apart by view paths, so a controller that changes its view paths per request no longer gets the schema of another request's view paths
- `rescue_from ActionController::OpenApi::ResponseValidationError` handlers can `render`. They raised `AbstractController::DoubleRenderError`, which hid the validation errors
- A request without a Rack input (`rack.input` is nil, as Rack 3 allows) is validated as an empty body. It raised `NoMethodError`
- Unquoted response statuses in YAML schemas (`200:`) are now read as `"200"`. They were read as integers, so those responses were never validated; mismatches this hid may now raise `ResponseValidationError`
- The RSpec matcher `conform_to_openapi_schema` works. It always failed with "uninitialized constant TestHelper". Errors other than a schema mismatch are now raised instead of being reported as a failed match
- `action_controller/open_api/rspec` also loads `assert_response_conforms_to_openapi_schema`, which was missing from the module it includes in request specs
