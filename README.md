# ActionController::OpenApi

A Rails gem that lets you place OpenAPI 3.1 operation schema files next to your view templates in `app/views/`. From those single files, you can:

- **Validate requests and responses** at runtime against your schemas
- **Derive Rails strong parameters** automatically with `openapi_body_params` and `openapi_query_params`
- **Generate OpenAPI 3.1 documentation** (served live via Redoc or precompiled as static files)
- **Verify responses in Minitest and RSpec** with built-in helpers
- **Import schemas directly in TypeScript 7.1+** with no code generation (via the included [`packages/content-mapper`](https://github.com/fsubal/action_controller-open_api/tree/main/packages/content-mapper) package)

**Requirements:** Ruby 3.1+ and Rails 7.0+ (`railties`, `actionpack`, and `json_schemer >= 2.0`).

## Installation

```bash
bundle add action_controller-open_api
```

To update from an older version, see [UPGRADING.md](https://github.com/fsubal/action_controller-open_api/blob/main/UPGRADING.md).

## Usage

### 1. Define schema files in `app/views`

Place a schema file next to the view templates for each controller action. Name it `<action>.schema.<ext>` with **no leading underscore**. A file with one is a [partial](#share-schemas-between-files).

Supported extensions (in precedence order if more than one exists for the same action):

1. `.schema.json`
2. `.schema.jsonc` (JSON with `//` and `/* */` comments and trailing commas)
3. `.schema.yaml`
4. `.schema.yml`

```text
app/
  views/
    items/
      index.schema.json
      show.schema.json
      create.schema.json
      show.json.jbuilder      # your regular view template
```

> **Tip:** If you plan to import your schemas from TypeScript using [`packages/content-mapper`](https://github.com/fsubal/action_controller-open_api/tree/main/packages/content-mapper), use `.schema.yaml`, `.schema.yml`, or `.schema.jsonc` instead of `.schema.json`. TypeScript does not let content mappers claim `.json` files.

Each file contains an [OpenAPI 3.1 Operation Object](https://spec.openapis.org/oas/v3.1.0#operation-object) describing parameters, request body, and responses. You do **not** need to write the URL path or HTTP method—those are inferred from your Rails routes.

OpenAPI 3.1 uses **JSON Schema 2020-12**, so two common OpenAPI 3.0 keywords differ:

| OpenAPI 3.0 | Write instead (OpenAPI 3.1) |
| --- | --- |
| `"type": "string", "nullable": true` | `"type": ["string", "null"]` |
| `"minimum": 0, "exclusiveMinimum": true` (or `exclusiveMaximum`) | `"exclusiveMinimum": 0` (or `"exclusiveMaximum": ...`) |

`nullable` is ignored (so `null` is rejected), and a boolean `exclusiveMinimum` or `exclusiveMaximum` raises an `ArgumentError` when validating a number.

```json
{
  "summary": "Get an item",
  "parameters": [
    {
      "name": "id",
      "in": "path",
      "required": true,
      "schema": { "type": "integer" }
    }
  ],
  "responses": {
    "200": {
      "description": "A single item",
      "content": {
        "application/json": {
          "schema": {
            "type": "object",
            "required": ["id", "name"],
            "properties": {
              "id": { "type": "integer" },
              "name": { "type": "string" }
            }
          }
        }
      }
    }
  }
}
```

For actions that accept a request body (such as `create` or `update`):

```json
{
  "summary": "Create an item",
  "requestBody": {
    "required": true,
    "content": {
      "application/json": {
        "schema": {
          "type": "object",
          "required": ["name"],
          "properties": {
            "name": { "type": "string" }
          }
        }
      }
    }
  },
  "responses": {
    "201": {
      "description": "Created item",
      "content": {
        "application/json": {
          "schema": {
            "type": "object",
            "required": ["id", "name"],
            "properties": {
              "id": { "type": "integer" },
              "name": { "type": "string" }
            }
          }
        }
      }
    }
  }
}
```

A few notes on writing schemas:

- **Regular expressions:** `pattern` is a JavaScript regular expression, as OpenAPI says, so `^` and `$` are the start and end of the whole string, not of a line. Ruby's `\A` and `\z` are an error.
- **Reusable definitions:** You can put shared schemas under `$defs` at the top level of a file and reference them with `"$ref": "#/$defs/Item"`. To use a schema in several files, make it a [partial](#share-schemas-between-files).
- **YAML syntax:** YAML files are parsed as YAML 1.1. Unquoted mapping keys such as `200:`, `no:`, and `on:` are kept as strings automatically. Unquoted YAML *values* like `yes`, `no`, `on`, and `off` are parsed as booleans. YAML aliases (`*name`) and unquoted dates are not supported.

#### Share schemas between files

A schema file with a leading underscore is a partial, like the view partial it can sit beside. It holds a schema instead of an operation:

```yaml
# app/views/users/_user.schema.yaml
type: object
required: [id, role]
properties:
  id: { type: integer }
  role: { $ref: "#/$defs/Role" }
$defs:
  Role: { enum: [admin, member] }
```

Refer to it from any schema, in an operation or in another partial, by its path from the file you are writing:

```yaml
# app/views/users/show.schema.yaml
responses:
  200:
    description: The user
    content:
      application/json:
        schema: { $ref: "./_user.schema.yaml" }
```

- Only a schema can be a `$ref`. A whole parameter, request body or response can't, and raises `InvalidSchemaFileError`. Refer to a partial from the `schema` inside it.
- Write the path with its extension, such as `../users/_user.schema.yaml` from another directory. The two files may be in different formats.
- A partial is referred to as a whole: `./_user.schema.yaml#/$defs/Role` is an error. Give `Role` a partial of its own instead.
- `#/$defs/...` in a partial means the partial's own `$defs`. Partials may refer to each other, and to themselves.
- A partial can have no `$id`. It is referred to by its path.
- The file must be in the same view path (such as `app/views`) as the operation.
- In the generated document, the partial is the component `users_user`, and its `Role` is `users_user_Role`. Where a `discriminator` chooses between partials, give it a `mapping`.
- The names `_parameters`, `_headers` and `_securitySchemes` are reserved. They work as partials today, but may get a meaning of their own, as [`_responses`](#declare-responses-for-many-actions) has.
- The gem doesn't connect a partial's schema to its view. `json.partial! "users/user"` needs a `$ref` of its own in the schema file.

#### Declare responses for many actions

Errors that a base controller renders, such as a `401` before an action or a `400` from `rescue_from`, are easy to forget in each file. Declare them once, in a file named `_responses`, with what an operation has under `responses`:

```yaml
# app/views/api/_responses.schema.yaml
400:
  description: The request doesn't match the schema
  content:
    application/json:
      schema: { $ref: "./_error.schema.yaml" }
401:
  description: Not signed in
  content:
    application/json:
      schema: { $ref: "./_error.schema.yaml" }
```

Every operation in the directory and below now has both, in validation, in the test helper, in the generated document and in TypeScript.

- **An operation's own responses come first.** It keeps its own `401`, and with a `4XX` or a `default` of its own it gets no common response that these cover.
- **Only the nearest file counts**, from the operation's directory up to the view path. Files aren't combined, so one further down that has only `{}` turns the common responses off there.
- **An operation without `responses` gets none**, since validation then passes every status.
- A schema in the file can refer to partials, but can have no `$defs`.
- Leave a response that means something different in each action, such as a `404`, in the operation. What is common is declared for every action, also for those that never return it.
- `bin/rails "action_controller_openapi:operation[api/items/show]"` prints an operation with its common responses.

### 2. Enable request and response validation

These methods are automatically included in all controllers (no `include` needed). Actions without a matching schema file are skipped, so it is safe to enable them on `ApplicationController`.

| Method | Use as | Validates |
| --- | --- | --- |
| `validate_by_openapi_schema!` | `around_action` | The request, then the response |
| `validate_request_by_openapi_schema!` | `before_action` | The request only |
| `validate_response_by_openapi_schema!` | `after_action` | The response only |

```ruby
class ItemsController < ApplicationController
  around_action :validate_by_openapi_schema!

  def show
    item = Item.find(params[:id])
    render json: item
  end

  def create
    item = Item.create!(openapi_body_params)
    render json: item, status: :created
  end
end
```

When code reloading is enabled (`config.enable_reloading`, or `config.cache_classes = false` before Rails 7.1—the default in `development`), schema files are read on every request so edits take effect without restarting the server. Otherwise, each schema (including the absence of one) is cached until the process restarts.

#### Validating only requests in production

Because responses are validated after the action runs, a response mismatch can turn a request that already succeeded (and may have saved a record) into a `500`. To validate requests everywhere while checking responses only in development and test:

```ruby
class ApplicationController < ActionController::Base
  before_action :validate_request_by_openapi_schema!
  after_action :validate_response_by_openapi_schema!, unless: -> { Rails.env.production? }
end
```

Note that an `after_action` does not run when a `before_action` renders early (for example, returning a `401`). With `around_action :validate_by_openapi_schema!`, that response **is** validated as long as the `around_action` is declared before the `before_action`.

#### Undeclared statuses

If a response status is not listed in the schema's `responses`, validation raises `ResponseValidationError`. Declare every status an action can return—by exact code (`"404"`), status class (`"4XX"`), or `"default"`—in its schema file or as a [common response](#declare-responses-for-many-actions).

These exceptions pass without being declared:

- `304`, which responds to a conditional GET (`stale?`) in place of `200`
- A response in a non-JSON media type that the client explicitly requested, or a bodyless response (such as `redirect_to` or `head`) to a non-JSON page request (the [test helper](#testing) only exempts `304`)
- Any response when the schema omits `responses` altogether

#### Actions that also serve HTML (and other media types)

How a request or response body is validated depends on whether its media type is declared in the schema's `content` object:

| | Declared in `content` | Not declared in `content` |
| --- | --- | --- |
| **Response** | JSON (including `+json`) is validated against its own schema; other types are skipped | Raises `ResponseValidationError`, unless the client explicitly requested that media type |
| **Request body** | JSON (including `+json`), `multipart/form-data`, and `application/x-www-form-urlencoded` are validated against their own schema if one is defined; other types are skipped | JSON is validated against the declared JSON schema (or else the form schema). Any other type raises, such as a form or `text/plain` sent to a JSON endpoint, as does a body without a `Content-Type` |

In practice:

- A browser opening the HTML page of a `respond_to` action needs nothing extra in the schema because the browser explicitly asks for `text/html`.
- A client that sends `Accept: application/json` or `*/*` (the default of `fetch`) and receives HTML **does** raise, because the action may be returning an HTML error page by mistake.
- The [test helper](#testing) does not inspect the request's `Accept` header: it fails on every undeclared media type.
- HTML form posts are never skipped automatically, because any client could otherwise bypass validation by changing its `Content-Type` header. If an action accepts form submissions, declare the media type in `requestBody.content`:

```json
"requestBody": {
  "content": {
    "application/json": { "schema": { "type": "object" } },
    "application/x-www-form-urlencoded": {}
  }
}
```

#### Bodies and type coercion

- **Missing request bodies:** A request without a body passes unless `requestBody` sets `"required": true`, matching the OpenAPI specification. Add `"required": true` wherever an action requires a body.
- **String coercion:** URL parameters, headers, and form fields arrive as strings, so the gem converts them to the `integer`, `number`, or `boolean` type declared by the schema (including inside arrays, objects, nullable types, `$ref`, `allOf`, `anyOf`, and `oneOf`). Booleans accept only `"true"` and `"false"`—Rails' `check_box` defaults (`"1"` / `"0"`) are rejected, so configure the checkbox to submit `"true"`/`"false"` or declare the field as a string. Numbers must be plain decimal (values like `0x1A` or `1_000` are rejected).

### 3. Use `openapi_body_params` and `openapi_query_params` for strong parameters

Both are available in every controller action, and return permitted parameters derived from the action's schema:

| Method | Returns |
| --- | --- |
| `openapi_body_params` | The properties that `requestBody` declares |
| `openapi_query_params` | The `parameters` declared with `"in": "query"` |

```ruby
class ItemsController < ApplicationController
  around_action :validate_by_openapi_schema!

  def index
    render json: Item.where(openapi_query_params)
  end

  def create
    # Permits :name, as declared in create.schema.json
    item = Item.create!(openapi_body_params)
    render json: item, status: :created
  end

  def update
    item = Item.find(params[:id])
    item.update!(openapi_body_params)
    render json: item
  end
end
```

- Follows local `$ref` (`#/$defs/...`), `allOf`, `anyOf`, and `oneOf`.
- Handles nested objects, arrays, and free-form objects (`"type": "object"` without `properties`, or with `additionalProperties`, where any key is permitted).
- When `requestBody.content` declares multiple media types, `openapi_body_params` uses the schema matching the current request's media type (falling back to JSON, then form).
- **Path parameters are in neither.** Read them from `params` (for example, `Item.new(user_id: params[:user_id], **openapi_body_params)`).
- **Values come from the request, not from `params`,** so a path `id` never stands in for one in the body. Changes that a `before_action` makes to `params` are not reflected either.
- Follows the schema to any depth, including arrays of arrays, arrays of free-form objects, and recursive schemas (such as a comment with nested replies).
- **A body that is an array** gives an array: `openapi_body_params.each { |attributes| Item.create!(attributes) }`. A body that is a lone string or number is not supported.
- **The copy that `wrap_parameters` adds** (`{"name": "a"}` also as `{"item": {"name": "a"}}`) is not included, so you can leave Rails' default on.
- **Undeclared keys are dropped,** and so are values whose shape differs from the schema, such as a hash where it declares an array. `config.action_controller.action_on_unpermitted_parameters` applies to both, as it does to `permit`. At the top level of the body only declared `properties` are kept, even if the schema has `additionalProperties`.

### 4. Handle validation errors

All exceptions raised by the gem inherit from `ActionController::OpenApi::Error` (a subclass of `StandardError`):

- `ActionController::OpenApi::RequestValidationError` — invalid parameters or request body (exposes `#validation_errors` and `#unsafe_details`)
- `ActionController::OpenApi::ResponseValidationError` — response body does not match the schema, or its status/media type is undeclared (exposes `#validation_errors` and `#unsafe_details`)
- `ActionController::OpenApi::MissingSchemaError` — `openapi_body_params` or `openapi_query_params` was called for an action without a schema file
- `ActionController::OpenApi::InvalidSchemaFileError` — a schema file could not be parsed, or has a `$ref` or `pattern` that can't be used (the message names the file)

Unless you rescue them, Rails responds to `RequestValidationError` with a `400` and to the others with a `500`. The `400` doesn't say what was wrong with the request, so rescue `RequestValidationError` to tell the client:

```ruby
class ApplicationController < ActionController::Base
  rescue_from ActionController::OpenApi::RequestValidationError do |e|
    render json: { errors: e.validation_errors.map { |error| error["error"] } }, status: :bad_request
  end

  rescue_from ActionController::OpenApi::ResponseValidationError do |e|
    Rails.logger.error(e.message)
    render json: { errors: ["Internal Server Error"] }, status: :internal_server_error
  end
end
```

Each entry of `validation_errors` also says where the problem is, so that a client can show it at the right field:

```json
[
  { "error": "value at `/pages/0/number` is not an integer", "pointer": "/pages/0/number", "type": "type" },
  { "error": "object at root is missing required properties: title", "pointer": "/title", "type": "required" },
  { "error": "Missing required query parameter: page", "pointer": "", "type": "required", "parameter": "page", "in": "query" }
]
```

- **`pointer`** is a [JSON Pointer](https://www.rfc-editor.org/rfc/rfc6901) into the body, `""` for the whole of it. For a missing property, it is where that would be. In an entry with `parameter`, it starts from the parameter's value (`/1` is the second of `ids[]`).
- **`type`** is the JSON Schema keyword that wasn't met: `required`, `type`, `enum`, `pattern`, `additionalProperties` and so on. A value that a `false` schema never allows has `schema`. Problems with the request or response as a whole have `media_type`, `invalid_json` or `undeclared_status`.
- **`error`** is for people, and may be reworded in any version. Don't match on it.

For `anyOf` and `oneOf`, there can be an entry for each alternative that didn't fit, about the same value.

> **Security note:** Do **not** render `e.unsafe_details`. It holds the raw errors of `json_schemer`, with the rejected values (such as passwords or private fields) and the entire schema, so take care when logging it too. `e.validation_errors` has neither, though the message for malformed JSON may quote a fragment of the body. For response validation errors, log the details on the server and return a generic error message to clients.

More behaviors to keep in mind:

- **The default `400`:** It is an entry in `config.action_dispatch.rescue_responses`, which you can override (`config.action_dispatch.rescue_responses["ActionController::OpenApi::RequestValidationError"] = :unprocessable_entity`). In request tests with `config.action_dispatch.show_exceptions = :rescuable` (the default for new apps since Rails 7.1), an invalid request therefore returns the `400` instead of raising in the test.
- **Discarded responses:** When response validation fails, the gem clears the response the action already rendered (body, `Content-Type`, and `Location`) and sets the status to `500` before raising `ResponseValidationError`. This lets a `rescue_from` handler call `render` without hitting a double-render error. However, a handler that only logs and renders nothing will send an **empty 500 response** rather than the original body. Already-committed/streaming responses (`ActionController::Live`) are left untouched. In development and test, leaving `ResponseValidationError` unrescued usually gives the clearest feedback.
- **Exceptions in actions:** Responses rendered inside a controller's own `rescue_from` handler (such as a `404` for `ActiveRecord::RecordNotFound`) bypass the response validator. Cover those responses with request tests.

#### Translate the messages

To show messages in your own words or language, choose the message by `type`, and use `pointer` (and `parameter`) to tell which field it is about. Do so wherever your translations are. If the frontend has them, render `e.validation_errors` whole and translate there. If Rails has them, translate in `rescue_from`:

```ruby
class ApplicationController < ActionController::Base
  rescue_from ActionController::OpenApi::RequestValidationError do |e|
    errors = e.validation_errors.map { |error| error.merge("error" => translate_validation_error(error)) }
    render json: { errors: errors.uniq }, status: :bad_request
  end

  private

  def translate_validation_error(error)
    # "/pages/0/title" is "pages/title", whichever page it is
    names = error["pointer"].split("/").drop(1).grep_v(/\A\d+\z/)
    field = [error["parameter"], *names].compact.join("/").presence || "request"
    label = I18n.t(field, scope: [:openapi_errors, :fields], default: field)

    I18n.t(error["type"], scope: [:openapi_errors, :types], field: label, default: :invalid)
  end
end
```

```yaml
# config/locales/openapi_errors.ja.yml
ja:
  openapi_errors:
    fields:
      request: リクエスト
      page: ページ番号
      pages/title: タイトル
    types:
      required: "%{field}を入力してください"
      type: "%{field}の形式が正しくありません"
      invalid: "%{field}が正しくありません" # any other type
```

The entries don't have the limits of the schema, such as the 3 of `minLength: 3`, so write messages that do without them.

### 5. Configure

Configure document-level settings that do not belong to a single action in an initializer:

```ruby
# config/initializers/openapi.rb
ActionController::OpenApi.configure do |config|
  # Default: { "title" => "API Documentation", "version" => "1.0.0" }
  config.info = {
    "title" => "My API",
    "version" => "1.0.0",
    "description" => "My application API"
  }

  # Optional: components/securitySchemes (documentation only; does not enforce auth)
  config.security_schemes = {
    "bearer" => { "type" => "http", "scheme" => "bearer" }
  }
end
```

An action's schema file can then reference the scheme with `"security": [{ "bearer": [] }]`. `config.security_schemes` is for documentation only—the gem does not check credentials at runtime.

See [Redoc's JavaScript](#redocs-javascript) below if you want to customize how Redoc is loaded.

## Document Generation

All schema files (`.schema.json`, `.schema.jsonc`, `.schema.yaml`, and `.schema.yml`) matching a Rails route are combined into a single **OpenAPI 3.1** document. Every field in an operation is preserved. These two have defaults. Code generators name methods and classes after them, and Redoc groups its menu by the tags:

| Field | Default, for `Api::V1::ItemsController#show` |
| --- | --- |
| `operationId` | `api_v1_items_show` |
| `tags` | `["api/v1/items"]` |

- Local `$defs` are moved to `components/schemas`. Files that define identical schemas under the same name share one component. When definitions differ, the later one is qualified with the action name (for example, `items_show_User`).
- Optional route segments are omitted unless the schema declares their path parameter, so `(/:locale)/items` becomes `/items`.
- Actions with multiple routes use the first matching route. Routes with multiple HTTP methods generate an operation for each method.
- Query array parameters are documented as `ids[]` (matching Rails' `ids[]=1&ids[]=2` convention), while you write `ids` in the schema file to match `params[:ids]`. Query object parameters receive `"style": "deepObject"` and `"explode": true` (`filter[name]=a`). Parameters that already specify another `style` or `"explode": false` are left unchanged.

### Several documents

An application with, say, a public and a private API can have a document for each, instead of one with everything:

```ruby
# config/initializers/openapi.rb
ActionController::OpenApi.configure do |config|
  config.document :public do |doc|
    doc.controllers = ["api/public"]
    doc.info = { "title" => "Public API", "version" => "1.0.0" }
    doc.security_schemes = { "apiKey" => { "type" => "apiKey", "in" => "header", "name" => "X-Api-Key" } }
  end

  config.document :private do |doc|
    doc.controllers = ["api/private", "admin"]
    doc.info = { "title" => "Private API", "version" => "1.0.0" }
  end
end
```

- `controllers` is required. Each is a controller path with all that is below it: `api/public` includes `api/public/v1/items`, but not `api/public_internal`. Documents may share controllers.
- Documents take nothing from `config.info` and `config.security_schemes`, which are then unused.
- Name the document wherever one is served or written. Leaving the name out is an error, so that a forgotten one doesn't publish the private API.

Where the public controllers have no namespace of their own, as with `ItemsController` beside `Admin::ItemsController`, list them:

```ruby
config.document :public do |doc|
  doc.controllers = ["items", "users"]
end

config.document :private do |doc|
  doc.controllers = ["admin"]
end
```

A controller missing from the list is only left out, and `precompile` and `export` warn about it. Taking everything but `admin` is shorter, but any internal namespace added later is then published without a warning, so keep it to documents that only your team sees:

```ruby
doc.controllers = Dir.children(Rails.root.join("app/views")) - ["admin"] # schema files are in app/views/<controller path>/
```

Mount the engine once for each document, naming it in `defaults`:

```ruby
# config/routes.rb
page = ActionController::OpenApi::DocumentPage::Engine

mount page, at: "/openapi/public", as: :public_openapi, defaults: { document: :public }

authenticate :admin_user do # Devise, for example: the engine has no authentication of its own
  mount page, at: "/openapi/private", as: :private_openapi, defaults: { document: :private }
end
```

Rails needs the `as:`, since two mounts can't have the same name.

```bash
DOCUMENT=public bin/rails action_controller_openapi:precompile            # to public/openapi/public/
DOCUMENT=public bin/rails 'action_controller_openapi:export[dist/public]'
```

Such an export has only the document's schema files, their routes and the partials they refer to. Both tasks warn about schema files that are in no document. `action_controller_openapi:routes` still writes all routes, and validation is the same for every action.

> **Warning:** A partial that a public schema refers to is published as a whole, descriptions included, even if private schemas share it. So is a `_responses` file that applies to one, in an export, with the partials it refers to. If you ran `precompile` before defining documents, also delete `public/openapi/`: its `openapi.json` still has everything.

### Mountable engine (development)

Mount the built-in Rails engine to browse interactive API documentation rendered with [Redoc](https://github.com/Redocly/redoc):

```ruby
# config/routes.rb
Rails.application.routes.draw do
  mount ActionController::OpenApi::DocumentPage::Engine, at: "/openapi"
end
```

This exposes:

- `GET /openapi` — Redoc UI
- `GET /openapi/openapi.json` — OpenAPI 3.1 JSON document

### Redoc's JavaScript

The documentation page loads Redoc's JavaScript in the browser, so it works for both standard and API-only Rails apps. In order of preference:

1. **Keep the default:** Loads Redoc `3.4.2` from the jsDelivr CDN with a pinned Subresource Integrity (SRI) hash. If the CDN ever serves a modified file, the browser refuses to run it.
2. **Use a different CDN version (with its hash):** Without `config.redoc_js_integrity`, the browser executes whatever the CDN returns.

   ```ruby
   ActionController::OpenApi.configure do |config|
     config.redoc_js_source = "https://cdn.jsdelivr.net/npm/redoc@3.4.1/bundles/redoc.standalone.js"
     config.redoc_js_integrity = "sha384-..."
   end
   ```

   Compute the hash from the npm package rather than from the CDN:

   ```bash
   npm pack redoc@3.4.1
   echo "sha384-$(tar -xzOf redoc-3.4.1.tgz package/bundles/redoc.standalone.js | openssl dgst -sha384 -binary | openssl base64 -A)"
   ```

3. **Host the file yourself (no CDN dependency):** Useful in offline environments, behind strict Content Security Policies, or when you do not want visitors contacting a third party. Save the bundle to `public/`:

   ```bash
   npm pack redoc@3.4.2
   tar -xzOf redoc-3.4.2.tgz package/bundles/redoc.standalone.js > public/redoc.standalone.js
   ```

   ```ruby
   config.redoc_js_source = "/redoc.standalone.js"
   ```

   Redoc is an ES module, so another origin (such as an asset host) must send CORS headers. Redoc still loads its logo image from `cdn.redoc.ly`.

An SRI hash or local copy protects against a file being replaced later, not against a compromised Redoc release. Only **Redoc 3** is supported (not Redoc 2), and `latest` URLs may move to a later major version, so use an exact one. The HTML written by `precompile` also contains an inline `<script>`, which any Content Security Policy must allow; the engine's page does not.

Redoc 3 sends anonymous usage data to Redocly by default. Both pages turn this off.

### Static precompilation (production)

Generate static files for hosting anywhere:

```bash
bin/rails action_controller_openapi:precompile
```

This writes:

- `public/openapi/openapi.json` — The OpenAPI 3.1 document
- `public/openapi/index.html` — Redoc HTML page with the spec embedded (loading [Redoc's JavaScript](#redocs-javascript) the same way as the engine)

> **Warning:** Rails serves static files in `public/` before matching routes. If you also mount `DocumentPage::Engine` at `/openapi`, the files in `public/openapi/` will shadow the engine and will not reflect later schema edits. Generate them only during deployment, keep `public/openapi` out of Git, and delete the directory to view the live engine again. The rake task prints a warning when it detects this.

### Export for another repository

When the frontend is in a repository of its own, write everything it needs to one directory:

```bash
bin/rails action_controller_openapi:export                  # to tmp/openapi
bin/rails 'action_controller_openapi:export[dist/schemas]'  # or elsewhere, from the Rails root
```

```text
tmp/openapi/
├── app/views/items/show.schema.yaml   # every schema file and partial, as written
├── config/openapi_routes.json         # generated from the current routes
├── openapi.json                       # the OpenAPI 3.1 document
└── index.html                         # the Redoc page
```

The schema files keep their paths, so the [TypeScript package](#typescript-integration) finds their routes wherever you put the directory. Hand it over as you like: as a CI artifact, an archive on a release, or an npm package, for which these variables add a `package.json`:

```bash
NPM_PACKAGE_NAME=@acme/api-schemas NPM_PACKAGE_VERSION=1.3.0 bin/rails action_controller_openapi:export
npm publish ./tmp/openapi
```

The task refuses a directory that isn't empty, so that deleted schemas don't stay in an export. Views of engines outside `Rails.root` are left out of the schema files and the routes. See [the skill's guide](https://github.com/fsubal/action_controller-open_api/blob/main/skills/action-controller-open-api/references/api-only.md#two-repositories) for how to choose between these ways and set up CI.

For iOS and Android apps, generate a client from `openapi.json`. [Another guide](https://github.com/fsubal/action_controller-open_api/blob/main/skills/action-controller-open-api/references/mobile.md) has the generators' settings, the schemas that Swift and Kotlin can decode, and how to keep released apps working.

### Inspecting operations and extracting JSON Schema

Inspect the full OpenAPI Operation object (with inferred path and HTTP method) for a single action:

```bash
bin/rails 'action_controller_openapi:operation[items/show]'
```

Extract the JSON response or request body schema—along with any `$defs` it references—to pipe into tools like [quicktype](https://quicktype.io/):

```bash
# Response schema (defaults to the first declared status code)
bin/rails 'action_controller_openapi:schema:response[items/show]'

# Specific status code
bin/rails 'action_controller_openapi:schema:response[items/show,200]'

# Request body schema
bin/rails 'action_controller_openapi:schema:request_body[items/create]'

# Pipe to quicktype to generate TypeScript types
bin/rails 'action_controller_openapi:schema:response[items/show]' | quicktype -l typescript -o item.ts --src-lang schema
bin/rails 'action_controller_openapi:schema:request_body[items/create]' | quicktype -l typescript -o create_item_params.ts --src-lang schema
```

## Testing

Verify that API responses conform to your OpenAPI schemas in Minitest or RSpec. Unlike `validate_by_openapi_schema!`, the test helper does not inspect the request's `Accept` header—it fails on every undeclared status (except `304`) and every undeclared media type.

### Minitest

```ruby
require "action_controller/open_api/test_helper"

class ItemsTest < ActionDispatch::IntegrationTest
  include ActionController::OpenApi::TestHelper

  test "GET /items/1 conforms to schema" do
    get "/items/1"
    assert_response_conforms_to_openapi_schema
  end
end
```

### RSpec

Using the assertion helper:

```ruby
# spec/rails_helper.rb
require "action_controller/open_api/test_helper"

RSpec.configure do |config|
  config.include ActionController::OpenApi::TestHelper, type: :request
end

# spec/requests/items_spec.rb
RSpec.describe "Items API", type: :request do
  it "conforms to the OpenAPI schema" do
    get "/items/1"
    assert_response_conforms_to_openapi_schema
  end
end
```

Or use the RSpec matcher (which also includes `TestHelper` automatically for `type: :request` specs):

```ruby
# spec/rails_helper.rb
require "action_controller/open_api/rspec"

# spec/requests/items_spec.rb
RSpec.describe "Items API", type: :request do
  it "conforms to the OpenAPI schema" do
    get "/items/1"
    expect(response).to conform_to_openapi_schema
  end
end
```

### Checking schema files

Validation passes over some mistakes without a word: a misspelt `requird` is ignored, and a file with the wrong name is never read. This task looks for them:

```bash
bin/rails action_controller_openapi:check
```

```text
app/views/designs/titles/update.schema.yaml
  error    path-parameter       /parameters/0
           "id" is not in the path /designs/{design_id}/title. Did you mean "design_id"?

28 schema files checked: 1 error, 0 warnings
```

It changes nothing, and fails if there are errors, so you can run it in CI. Warnings alone don't fail it.

| Error | Meaning |
| --- | --- |
| `invalid-file` | The file can't be read, such as for its syntax, a missing partial or a `pattern` that isn't a JavaScript one |
| `file-name-mismatch` | A file with a leading underscore holds an operation, one without it holds a schema, or `_responses` holds no responses by status |
| `invalid-schema` | JSON Schema doesn't allow the value of a keyword, such as `type: strng` |
| `unknown-keyword` | JSON Schema has no such keyword, such as `nullable`, or an operation no such field. Those that start with `x-` are fine |
| `unresolved-ref` | A `$ref` leads nowhere |
| `path-parameter` | The `path` parameters are those of none of the action's routes |
| `stale-document` | A document that `precompile` wrote to `public/openapi/` is out of date |
| `stale-routes` | `config/openapi_routes.json` is out of date |

| Warning | Meaning |
| --- | --- |
| `no-route` | No route leads to the action, as when you write the schema first |
| `missing-schema` | An action has a route but no schema file, though others of its controller do, or a document has its controller. `new` and `edit` are left out |
| `required-not-listed` | A name in `required` isn't in `properties` |
| `undeclared-400` | An operation takes parameters or a body, but declares no `400` for invalid ones, itself or as a [common response](#declare-responses-for-many-actions) |
| `reserved-name` | A partial has a name that a later version may use for something else |

`FORMAT=json` prints a list of objects with `file`, `severity`, `id`, `pointer` (a JSON Pointer into the file) and `message`. The ids are stable; the messages may change.

## TypeScript Integration

The optional npm package [`action-controller-open-api`](https://github.com/fsubal/action_controller-open_api/tree/main/packages/content-mapper) (`npm install action-controller-open-api`) uses TypeScript 7.1's content mapper feature so your frontend can import `.schema.yaml`, `.schema.yml`, and `.schema.jsonc` files directly as typed modules—with no code generation step—and call endpoints through a lightweight typed `fetch` client.

You can also export the path and HTTP method of each schema file to `config/openapi_routes.json`:

```bash
bin/rails action_controller_openapi:routes
```

In CI, `bin/rails action_controller_openapi:routes:check` fails if the file is out of date.

The TypeScript client can then [infer each endpoint's route](https://github.com/fsubal/action_controller-open_api/blob/main/packages/content-mapper/README.md#paths-and-methods-from-the-routes) from that file instead of requiring you to repeat the path and method. Examples you write in a schema file can be [imported in your frontend tests](https://github.com/fsubal/action_controller-open_api/blob/main/packages/content-mapper/README.md#examples-in-tests), typed by the schema. See [`packages/content-mapper/README.md`](https://github.com/fsubal/action_controller-open_api/blob/main/packages/content-mapper/README.md) for setup details and limitations.

## Agent Skill

[`skills/action-controller-open-api`](https://github.com/fsubal/action_controller-open_api/blob/main/skills/action-controller-open-api/SKILL.md) is a step-by-step setup guide written for AI coding agents (and helpful for humans too). It covers adding this gem and its TypeScript package to both monolithic and API-only Rails apps, [agreeing on schemas first](https://github.com/fsubal/action_controller-open_api/blob/main/skills/action-controller-open-api/references/contract-first.md) when the frontend is in another repository, [generating clients for iOS and Android apps](https://github.com/fsubal/action_controller-open_api/blob/main/skills/action-controller-open-api/references/mobile.md), configuring VS Code, and avoiding common pitfalls. To use it with Claude Code, copy the directory into your project's `.claude/skills/`.

## Versioning

The gem follows [Semantic Versioning](https://semver.org/spec/v2.0.0.html): what is listed here changes incompatibly only in a new major version. Versions before 1.0.0 made no such promise, and [CHANGELOG.md](https://github.com/fsubal/action_controller-open_api/blob/main/CHANGELOG.md) marks what they broke.

| | Stays the same | May change at any time |
| --- | --- | --- |
| Controllers | The names and behavior of the `validate_*` methods, `openapi_body_params` and `openapi_query_params` | |
| Exceptions | The classes and what they inherit from. In `validation_errors`, the keys, the meaning of `"type"` and `"pointer"`, and one entry for each missing property | The text of messages, `"error"` included, the order of entries, and what is in `unsafe_details` |
| Configuration | `config.*`, `config.document`, and the mountable engine with its two URLs | The version of Redoc, and how the page looks |
| Schema files | Where they are, their names, which extension comes first, what a `$ref` can refer to, and how `_responses` is found | |
| Rake tasks | Names, arguments, environment variables, exit codes, the paths they write to, and the keys and ids of `FORMAT=json` | What they print for people |
| The OpenAPI document | That it is OpenAPI 3.1, the paths, the default `operationId` and `tags`, and the names of components | The order of keys, and additions |
| `config/openapi_routes.json` | Its format, `"version": 1` | |
| Test helpers | The names of the assertion and the matcher, and what passes | The text of failures |

What the [API documentation](https://www.rubydoc.info/gems/action_controller-open_api) leaves out is internal, and may change at any time.

Some changes need a rule of their own:

- **Stricter validation.** Where a bug lets a value pass that its schema refuses, a minor version may fix it. The changelog marks this as **Stricter**, as requests or responses that passed may then fail. A change to what this README says is a breaking one.
- **New checks.** `action_controller_openapi:check` gets new ones as warnings, so that an update doesn't fail your CI. They can become errors in a major version.
- **Generated files.** A minor version may add to the document. If you commit it, run `precompile` again after an update, or `check` reports `stale-document`.
- **Special file names.** Only the [reserved names](#share-schemas-between-files) can become special in a minor version.
- **Removals.** What will be removed warns in a minor version first, and goes in the next major one.
- **Ruby and Rails.** A minor version may drop one that its maintainers no longer support. Bundler then keeps the last version of the gem that works with yours.
- **Security.** A fix may break any of these rules if there is no other way. The changelog then says why.

The [TypeScript package](https://github.com/fsubal/action_controller-open_api/blob/main/packages/content-mapper/README.md#versions) has versions of its own.

## Development

After checking out the repository:

```bash
bundle install
bundle exec rspec
```

A minimal dummy Rails app lives at `test/dummy/` for manual testing:

```bash
bundle exec rake dummy:server
```

To run tests for the TypeScript package:

```bash
cd packages/content-mapper
npm ci && npm ci --prefix example
npm test
```

For an overview of how the gem is structured and how data flows through it, see [ARCHITECTURE.md](https://github.com/fsubal/action_controller-open_api/blob/main/ARCHITECTURE.md).

## Contributing

Bug reports and pull requests are welcome on GitHub at https://github.com/fsubal/action_controller-open_api.

## License

This gem is available as open source under the terms of the [MIT License](https://opensource.org/licenses/MIT).
