---
name: action-controller-open-api
description: Set up and use the action_controller-open_api gem and its TypeScript content mapper in a Rails project. Use when adding `action.schema.yaml` files beside views, validating requests or responses against them, importing them from TypeScript with `fromOperation`, sharing them with a frontend in another repository (API-only Rails), generating Swift or Kotlin clients for iOS and Android apps and keeping released apps working, agreeing on schemas before either side is implemented (schema-driven, contract-first development, mocks from `examples`), or when an editor, tsc, ESLint, a bundler or CI doesn't understand an imported `.schema.yaml`.
---

# action_controller-open_api in a Rails project

One schema file per action sits beside the views. Rails validates against it, and TypeScript imports the same file with types. Nothing is generated except `config/openapi_routes.json`.

```
app/views/users/show.schema.yaml   # an OpenAPI Operation Object, with no path or method
config/openapi_routes.json          # generated from the routes, committed
```

## Pick the setup

| The project | Read |
|---|---|
| Frontend inside the Rails repository (vite_ruby, jsbundling-rails) | [references/monolith.md](references/monolith.md) |
| API-only Rails, frontend in another directory or repository | [references/api-only.md](references/api-only.md) |
| Schemas agreed on first, then Rails and a separate frontend built in parallel | [references/contract-first.md](references/contract-first.md), after api-only.md |
| An iOS or Android app | [references/mobile.md](references/mobile.md) |
| An editor shows errors that `tsc` doesn't, or no types at all | [references/vscode.md](references/vscode.md) |

The rest of this file applies to all setups, though an app needs only the Rails parts. Look at the project first: `package.json` (bundler, TypeScript version, ESLint), `config/application.rb` (`api_only`), any existing `.vscode/`, and whether views already have schema files.

## Install

```sh
bundle add action_controller-open_api
npm install action-controller-open-api
npm install -D typescript@^7.1.2
```

To update an app from an older version, follow [UPGRADING.md](https://github.com/fsubal/action_controller-open_api/blob/main/UPGRADING.md) in order.

The two have versions of their own. If the npm package can't read the gem's `config/openapi_routes.json`, its error says which to update.

The gem needs Ruby 3.1 and Rails 7.0 or later. With Rails before 8.1, `render json:` fails under json 3 (`unknown keyword: quirks_mode`), with this gem or without: add `gem "json", "< 3"`.

The npm package needs TypeScript 7.1 and Node 22.18 or later. If the project uses ESLint or other tools built on TypeScript, read [TypeScript 7 beside older tools](#typescript-7-beside-older-tools) before upgrading.

## Write a schema

```yaml
# app/views/users/show.schema.yaml
summary: Get a user
parameters:
  - { name: id, in: path, required: true, schema: { type: integer } }
responses:
  200:
    description: The user
    content:
      application/json:
        schema: { $ref: "#/$defs/User" }
  404:
    description: Not found
    content:
      application/json:
        schema: { type: object, required: [error], properties: { error: { type: string } } }
$defs:
  User:
    type: object
    required: [id, name]
    properties: { id: { type: integer }, name: { type: string } }
```

- **Use `.schema.yaml` or `.schema.jsonc`, not `.schema.json`.** TypeScript gives `.json` files to no mapper, so the import is the raw JSON, and `fromOperation` rejects it. If both exist for one action, the gem reads the `.json`.
- **Schemas are OpenAPI 3.1** (JSON Schema 2020-12). Write `type: [string, "null"]`, not `nullable: true`, which is ignored, and `exclusiveMinimum: 0`, not `exclusiveMinimum: true`, which raises an `ArgumentError`.
- Name the file after the action, with no leading underscore: `show`, not `_show`. A leading underscore makes a partial, and the gem ignores an operation in one, with a warning.
- **List `required`.** A property that isn't in it is `T | undefined` in TypeScript, and Rails won't notice when it is missing.
- **`pattern` is a JavaScript regular expression**: `^[a-z]+$`, never `\A[a-z]+\z`, which raises `InvalidSchemaFileError`.
- Name an array in the query `ids`, not `ids[]`, and send it as `ids[]=1&ids[]=2`. The client and the generated document add the brackets.
- **Declare every status the action returns**, errors included. On any other, validation and `conform_to_openapi_schema` fail, and the client rejects with `UnexpectedStatusError`. `4XX` and `default` work.
- **Declare what a base controller renders once**, in `_responses.schema.yaml` (version 0.5.0 or later of the gem and 0.4.0 or later of the npm package): `app/views/api/_responses.schema.yaml` holds `400: {…}` and `401: {…}`, as under `responses`, for every operation in the directory and below. An operation's own responses come first, only the nearest file counts, and its schemas can refer to partials but have no `$defs`.
- `$ref` reaches `#/$defs/<name>` in the same file, and partials. **To share a schema between files, make it a partial** (version 0.2.0 or later of both the gem and the npm package): `app/views/users/_user.schema.yaml` holds the schema itself, with `$defs` of its own if needed, and others refer to it by relative path with the extension, `$ref: "./_user.schema.yaml"` or `"../users/_user.schema.yaml"`. No `#/…` may follow the path. Don't name one `_parameters`, `_headers` or `_securitySchemes`, which are reserved. Only a schema can be a `$ref`, not a whole parameter, `requestBody` or response. In TypeScript, `import type { Schema as User } from "../views/users/_user.schema.yaml"` gives its type.
- **Write `examples` for the frontend's tests**, beside `schema` under a media type: `examples: { admin: { value: {…} } }`. TypeScript imports them, typed: `import usersShow, { examples } from "….schema.yaml"`, then `examples.responses[200].admin` or `examples.body.<name>`. A lone `example` is named `default`. This needs version 0.3.0 or later of the npm package.
- YAML aliases (`*name`) and unquoted dates are errors. Unquoted `yes`, `no`, `on` and `off` are booleans as values, and plain strings as keys.
- **Write `required: true` in `requestBody`** where the action needs a body. Without it, a request with no body at all passes, and `body` is optional in TypeScript.

## Validate in Rails

```ruby
class ApplicationController < ActionController::Base # or ActionController::API
  around_action :validate_by_openapi_schema!, if: -> { Rails.env.local? } # Rails 7.1+; an action with no schema file is let through

  rescue_from ActionController::OpenApi::RequestValidationError do |e|
    render json: { errors: e.validation_errors.map { |error| error["error"] } }, status: :bad_request
  end
end
```

- Edits to schema files take effect on the next request where code reloading is on (`config.enable_reloading`, or `config.cache_classes = false` before Rails 7.1), as in development by default. Elsewhere the gem caches each one for the life of the process, "no such file" too, so restart after a change.
- To show errors at a form's fields, render `e.validation_errors` whole: each entry has `"pointer"` (`/pages/0/title`, `""` for the whole body), `"type"` (the JSON Schema keyword, such as `required`) and, for a parameter, `"parameter"` and `"in"` (version 0.4.0 or later of the gem; before, only `"error"` says where). Don't match on the text of `"error"`.
- **Never render `e.unsafe_details`**: it holds the rejected values, passwords included, and the entire schema. `e.validation_errors` has neither (version 0.3.0 or later of the gem; before, each entry had them under `"details"`).
- Without the `rescue_from`, an invalid request still gets a 400, but not the reasons. In request specs with `show_exceptions = :rescuable` it is that 400, not an exception.
- **A `rescue_from` for `ResponseValidationError` must `render`.** The gem discards the action's response and sets the status to 500 before raising, so a handler that only logs sends an empty 500. In development and test, leaving the error unrescued shows it best.
- An action that also renders HTML needs nothing for a browser's page view, but HTML in reply to `Accept: application/json` or `*/*` raises, as does an HTML form post whose media type isn't declared. See [monolith.md](references/monolith.md#actions-that-also-serve-html).
- A response rendered by a `rescue_from`, such as a 404 for `RecordNotFound`, is **not** validated: the exception skips the check. Cover those with a request spec.
- With the above, invalid requests reach the action in production. To refuse them there too without risking a 500 for a mismatched response, validate the two sides apart:

  ```ruby
  before_action :validate_request_by_openapi_schema!
  after_action :validate_response_by_openapi_schema!, if: -> { Rails.env.local? }
  ```

- An undeclared status raises `ResponseValidationError`, also a 401 rendered by a `before_action` that is declared after the `around_action`. Exempt are 304 and non-JSON that the client requested, such as a page's redirect.
- `openapi_body_params` permits the request body, for `user.update!(openapi_body_params)`, and `openapi_query_params` the query. Where the schema declares the body as an array, `openapi_body_params` is one (version 0.4.0 or later of the gem; before, it was empty). Neither has path parameters: read those from `params[:user_id]`. Both read the request, so changes that a `before_action` makes to `params` don't show. Both follow the schema to any depth, also one that refers to itself.

Tests are what keep the types true, since the client doesn't check responses at run time:

```ruby
require "action_controller/open_api/rspec" # in rails_helper.rb; for Minitest, action_controller/open_api/test_helper

get "/users/1"
expect(response).to conform_to_openapi_schema
```

## Write the routes

```sh
bin/rails action_controller_openapi:routes   # writes config/openapi_routes.json
```

Commit it, and run it again after changing a route or adding, renaming or removing a schema file. In CI:

```sh
bin/rails action_controller_openapi:routes:check
```

It writes nothing, and fails if the file is missing or out of date. Skipped routes are only warnings.

For a frontend in another repository, `bin/rails action_controller_openapi:export` writes the schema files, the routes and the document to one directory; see [api-only.md](references/api-only.md#two-repositories).

A route under an optional segment, such as `scope "(:locale)"`, is skipped with a warning, as is an action routed inside a mounted engine. Of an action's several routes, the one whose `{names}` are the schema's path parameters is taken; where more than one fits, there is a type error. For these, write the path and method yourself: `fromOperation("/users/{id}", "GET", usersShow)`.

## Check the schema files

After writing or changing them, and in CI (version 0.5.0 or later of the gem):

```sh
bin/rails action_controller_openapi:check   # FORMAT=json for a list to parse
```

It finds what validation ignores: misspelt keywords, `nullable`, path parameters that no route has, a file whose name doesn't fit what it holds, and generated files that are out of date. **Fix every error.** Warnings don't fail it: `no-route` and `missing-schema` are normal while the schema is ahead of the code, or behind it. For `undeclared-400`, add the 400 to `_responses.schema.yaml`.

## The documentation page

Optional. `mount ActionController::OpenApi::DocumentPage::Engine, at: "/openapi"` serves it, and `bin/rails action_controller_openapi:precompile` writes it to `public/openapi/`. Neither adds authentication. With both at `/openapi`, the written files hide the engine and go stale: write them only where you deploy. API-only Rails needs nothing more. `config.info` and `config.security_schemes` set the document's `info` and `components/securitySchemes`.

By default the document has every schema file. Where public and private APIs share the application, define one for each (version 0.3.0 or later of the gem):

```ruby
config.document :public do |doc|
  doc.controllers = ["api/public"] # controller paths, each with all below it
  doc.info = { "title" => "Public API", "version" => "1.0.0" } # config.info isn't used
end
```

Then each mount needs `as: :public_openapi, defaults: { document: :public }`, and `precompile` and `export` need `DOCUMENT=public`; without a name they fail with `No document is named`. A partial that a public schema refers to is published whole.

- **The visitor's browser loads Redoc 3.4.2 from the jsDelivr CDN**, checked against a hash. Keep this default where the CDN can be reached.
- Without network access, or where a Content Security Policy blocks jsDelivr, put the file in `public/` and point to it:

  ```sh
  npm pack redoc@3.4.2
  tar -xzOf redoc-3.4.2.tgz package/bundles/redoc.standalone.js > public/redoc.standalone.js
  ```

  ```ruby
  # config/initializers/openapi.rb
  ActionController::OpenApi.configure { |config| config.redoc_js_source = "/redoc.standalone.js" }
  ```

- For another version from a CDN, set `redoc_js_source` to its URL and `redoc_js_integrity` to its `sha384-…` hash. Without the hash, the browser runs whatever the CDN serves.
- **Only Redoc 3 works.** Version 2 leaves the page blank.
- Redoc is an ES module: if `redoc_js_source` is on another origin, that origin must send CORS headers.
- Redoc loads its logo image from `cdn.redoc.ly`, even with a copy in `public/`. Its telemetry, on by default in Redoc 3, is turned off.
- The HTML that `precompile` writes has an inline script, which a Content Security Policy must allow. The engine's page has none.

## Configure TypeScript

```jsonc
// tsconfig.json
{
  "compilerOptions": { "target": "es2023", "module": "esnext", "moduleResolution": "bundler", "strict": true, "noEmit": true },
  "contentMappers": [{ "package": "action-controller-open-api" }],
  "include": ["app/frontend"] // the importing code; imported schema files needn't be here
}
```

```sh
tsc --noEmit --runExternalCode
```

Without `--runExternalCode`, tsc fails with `TS18068`. The flag can't be set in `tsconfig.json`, so put it in the `package.json` script that people and CI run.

## Call an endpoint

```ts
import usersShow from "../views/users/show.schema.yaml";
import { unwrap } from "action-controller-open-api/client";
import { fromOperation } from "./api"; // from createClient(); see the setup's reference

export const getUser = fromOperation(usersShow); // GET /users/{id}

const res = await getUser({ path: { id: 1 } });
if (res.ok) res.data.name;
else if (res.status === 404) res.data.error;

const user = await unwrap(getUser({ path: { id: 1 } })); // or throw, as React Query wants; narrow with getUser.isError(e)
```

Always give the import its extension. Paths come from the routes in full, so `baseUrl` is the origin alone: with `namespace :api`, `/api` is already in the path.

## TypeScript 7 beside older tools

The `typescript` 7 package has no JavaScript compiler API, which many tools import. As of December 2026 `typescript-eslint` accepts `<6.1` and `ts-jest` `<7`. Install both versions, with the older one under the usual name:

```jsonc
// package.json
"scripts": { "typecheck": "node node_modules/typescript-7/bin/tsc --noEmit --runExternalCode" },
"devDependencies": {
  "typescript": "~6.0.0",
  "typescript-7": "npm:typescript@^7.1.2"
}
```

- Plain `tsc` is then the old one, which knows no content mappers. Set VS Code's `js/ts.tsdk.path` to `./node_modules/typescript-7`.
- ESLint's **typed** rules run on the old TypeScript and see schema imports as unresolved, so `no-unsafe-*` reports false errors. Turn those rules off for the files that import schemas, or use untyped rules.
- For Jest use `action-controller-open-api/jest`; Vitest works through the Vite plugin.
- `vue-tsc`, `svelte-check` and the like were not tried. Check that they run on TypeScript 7 before promising types in templates.

## When something fails

| Symptom | Cause |
|---|---|
| `TS18068: Content mappers require the '--runExternalCode'…` | The flag is missing from the command |
| `TS18075: The content mapper package … could not be resolved` | `node_modules` isn't installed where the tsconfig is |
| `Cannot find module '….schema.yaml'` | The tsconfig in effect lacks `contentMappers`, or an older TypeScript is running |
| `Cannot find module './_….schema.yaml'`, in a schema file | Its `$ref` names a partial that doesn't exist |
| `TS2322`, `TS2353` or `TS2741` in a schema file | An example there doesn't fit its schema: fix the one that is wrong |
| `Could not read the schema file …: $ref …` | The gem can't use a reference to a partial; the message says why |
| `… has no default export` | The schema file has an error: open it, or run `tsc`. In an editor, also see [vscode.md](references/vscode.md) |
| `… is not a module`, only in the editor | The mapper couldn't start; see [vscode.md](references/vscode.md) |
| `Property 'route' is missing` | The action isn't in `config/openapi_routes.json`: run the task and read its warnings |
| `Several routes fit the schema` | More than one route of the action has the schema's path parameters: write the path and method, `fromOperation("/v2/items", "GET", itemsIndex)` |
| Missing `parameters`, `body` on a schema import | It is a `.schema.json` |
| `No loader is configured for ".yaml" files` | esbuild runs without the plugin |
| Rails still validates against the old schema | Code reloading is off in this environment: restart the server |
| `Request body has no Content-Type` | The client must send `Content-Type: application/json`, or the type that the schema declares |
| `… which the schema does not declare` | The request or response is in a media type missing from `content`; see [monolith.md](references/monolith.md#actions-that-also-serve-html) |
| `The response has status …, which the schema does not declare` | Add the status to `responses` |
| A blank documentation page | The browser's console says why: the CDN or `precompile`'s inline script is blocked, the hash doesn't match, or `redoc_js_source` is Redoc 2 or on an origin without CORS headers |
| An empty 500 response | A `rescue_from` for `ResponseValidationError` doesn't `render` |
| `UnexpectedStatusError` | The status isn't declared, e.g. a 401 or 422 from a `before_action` |

## Finish

Check each of these rather than assuming it:

1. `tsc --noEmit --runExternalCode` passes, and fails when you misspell a property of `res.data`. A pass alone may mean the types are `any`.
2. The production build succeeds with the project's own command.
3. A request spec with `conform_to_openapi_schema` passes.
4. CI and the Docker build have `app/views` and `config/openapi_routes.json` before they build the frontend.
