# ActionController::OpenApi

A Rails plugin that generates OpenAPI documentation from schema files placed alongside your views, and validates requests and responses against those schemas at runtime.

## Installation

The gem is not on RubyGems yet. Add this line to your application's Gemfile to install it from GitHub:

```ruby
gem 'action_controller-open_api', github: 'fsubal/action_controller-open_api'
```

And then execute:

```bash
bundle install
```

## Usage

### 1. Define schema files in `app/views`

Place `.schema.json` files (or `.schema.jsonc` / `.schema.yaml` / `.schema.yml`) next to your view templates. The file name must follow the `<action>.schema.json` convention, with no leading underscore (a `_show.schema.json` is ignored with a warning):

```
app/
  views/
    items/
      index.schema.json
      show.schema.json
      create.schema.json
      show.json.jbuilder      # your regular view template
```

`.schema.jsonc` is JSON that may contain `//` and `/* */` comments and trailing commas. If an action has several schema files, `.schema.json` wins, then `.schema.jsonc`, `.schema.yaml` and `.schema.yml`.

Each schema file describes the **operation** for that controller action — parameters, request body, and responses — following the [OpenAPI 3.1 Operation Object](https://spec.openapis.org/oas/v3.1.0#operation-object) format. You don't need to specify the path or HTTP method; those are inferred from Rails routes.

Schemas are those of OpenAPI 3.1, which are JSON Schema 2020-12. Two keywords of OpenAPI 3.0 differ:

| OpenAPI 3.0 | Write instead |
| --- | --- |
| `"type": "string", "nullable": true` | `"type": ["string", "null"]` |
| `"minimum": 0, "exclusiveMinimum": true` (and `exclusiveMaximum`) | `"exclusiveMinimum": 0` |

`nullable` is ignored, so `null` is rejected. A boolean `exclusiveMinimum` or `exclusiveMaximum` raises an `ArgumentError` when a number is validated.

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

For actions with a request body (e.g. `create`, `update`):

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

### 2. Enable request/response validation

These methods are automatically available in all controllers:

| Method | Use as | Validates |
| --- | --- | --- |
| `validate_by_openapi_schema!` | `around_action` | The request, then the response |
| `validate_request_by_openapi_schema!` | `before_action` | The request |
| `validate_response_by_openapi_schema!` | `after_action` | The response |

```ruby
class ItemsController < ApplicationController
  around_action :validate_by_openapi_schema!

  def show
    item = Item.find(params[:id])
    render json: item
  end

  def create
    item = Item.create!(item_params)
    render json: item, status: :created
  end
end
```

Where code reloading is enabled (`config.enable_reloading`, or `config.cache_classes = false` before Rails 7.1), schema files are read on every request, so edits take effect without restarting the server. Otherwise each schema is read once and cached until the process restarts.

#### Validating only requests in production

A response is validated after the action has run, so a mismatch turns a request that succeeded, and may have saved a record, into a 500. To refuse invalid requests everywhere but check responses only in development and test:

```ruby
class ApplicationController < ActionController::Base
  before_action :validate_request_by_openapi_schema!
  after_action :validate_response_by_openapi_schema!, unless: -> { Rails.env.production? }
end
```

An `after_action` doesn't run when a `before_action` has rendered, so a 401 from one isn't validated this way. With `validate_by_openapi_schema!` it is, if that `before_action` is declared later.

#### Undeclared statuses

A response whose status isn't among the schema's `responses` raises `ResponseValidationError`, so declare every status the action returns, by number (`"404"`), by class (`"4XX"`) or as `"default"`. These pass undeclared:

- 304, which answers a conditional GET (`stale?`) in place of a 200
- a response in a non-JSON type that the client requested, such as the redirect after an HTML form post (the [test helper](#testing) doesn't allow this)
- any response, if the schema has no `responses` at all

#### Actions that also serve HTML

Only JSON is validated against an `application/json` schema. What happens to other media types depends on whether the schema's `content` declares them:

| | Declared | Not declared |
| --- | --- | --- |
| Response | JSON (also `+json`) is validated against its own schema, others are not validated | Raises, unless the client requested that type |
| Request body | JSON (also `+json`), `multipart/form-data` and `application/x-www-form-urlencoded` are validated against their own schema if they have one, others are not validated | Validated as the declared JSON type, or else as the declared form, so a form sent for JSON raises |

So the HTML page of a `respond_to` action needs nothing in the schema when a browser opens it. A client that sends `Accept: application/json` or `*/*` (the default of `fetch`) and gets HTML does raise, because the action may be returning HTML by mistake. The [test helper](#testing) doesn't look at what was requested: it fails on every undeclared media type.

If an action also accepts HTML form posts, declare them. Forms are not skipped automatically, since any client could then avoid validation by changing its `Content-Type`:

```json
"requestBody": {
  "content": {
    "application/json": { "schema": { "type": "object" } },
    "application/x-www-form-urlencoded": {}
  }
}
```

#### Bodies and types

- A request without a body passes unless `requestBody` has `"required": true`, as in OpenAPI. Add that wherever the action needs the body.
- URLs, headers and forms carry only strings, so a value is converted to the `integer`, `number` or `boolean` its schema asks for, also inside arrays and objects. A boolean is `true` or `false`: the `1` and `0` of Rails' `check_box` are refused, so give it `"true", "false"` as its values or declare a string.

### 3. Use `openapi_params` for strong parameters

`openapi_params` is available in every controller action. It derives a `params.permit(...)` call directly from the schema's `requestBody` properties and `query` parameters — no manual permit list needed:

```ruby
class ItemsController < ApplicationController
  around_action :validate_by_openapi_schema!

  def create
    # equivalent to params.permit(:name)
    # derived from the requestBody properties in create.schema.json
    item = Item.create!(openapi_params)
    render json: item, status: :created
  end
end
```

It follows `$ref`, `allOf`, `anyOf` and `oneOf`, and handles nested objects, arrays and free-form objects (`"type": "object"` without `properties`, or with `additionalProperties`, where every key is permitted). If the body has several media types, the request's decides. Two things it can't express, because `permit` can't: the items of an array of arrays, and of an array of free-form objects, are dropped. Read those from `params`. A schema that refers to itself, such as a comment with replies, raises `RecursiveSchemaError`, because `permit` needs a fixed depth: call `params.permit` yourself there. Validation has no such limit.

Query parameters are also included. Path parameters are excluded, so that `item.update!(openapi_params)` doesn't assign `id`: read them from `params`, as in `Item.new(user_id: params[:user_id], **openapi_params)`. Header and cookie parameters are excluded too (they are not part of the Rails params hash).

### 4. Handle validation errors

When validation fails:

- **Invalid request** (bad parameters or request body) — raises `ActionController::OpenApi::RequestValidationError`
- **Invalid response** (response body doesn't match schema, or its status isn't declared) — raises `ActionController::OpenApi::ResponseValidationError`

Both inherit from `ActionController::OpenApi::Error` (which inherits from `StandardError`). Unless you rescue them, Rails answers both with a 500, so rescue at least the first:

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

**Don't render `validation_errors` whole.** Beside the message in `"error"`, `"details"` can hold the value that was refused, such as a password or a record's private field, and the entire schema. For a response, even the messages tell a client only about a bug of yours, so log them instead.

When response validation fails, the response that the action rendered is discarded before the error is raised: its body, `Content-Type` and `Location` are cleared and the status is set to 500. That is what lets the handler above call `render`. A handler that renders nothing (e.g. one that only logs) therefore sends an empty 500 response, not the original one. A response that is already being streamed (`ActionController::Live`) is left as it is.

### 5. Configure

Set the parts of the OpenAPI document that belong to no single action in an initializer:

```ruby
# config/initializers/openapi.rb
ActionController::OpenApi.configure do |config|
  config.info = {
    "title" => "My API",
    "version" => "1.0.0",
    "description" => "My application API"
  }

  # components/securitySchemes
  config.security_schemes = {
    "bearer" => { "type" => "http", "scheme" => "bearer" }
  }
end
```

A schema file then names the scheme that its action needs, with `"security": [{ "bearer": [] }]`. This is for the document only: the gem doesn't check credentials.

## TypeScript

[`packages/content-mapper`](packages/content-mapper) lets TypeScript 7.1 import `.schema.yaml` and `.schema.jsonc` files as typed modules, and call them with a typed `fetch` client.

`bin/rails action_controller_openapi:routes` writes the path and method of each schema file to `config/openapi_routes.json`, from which the client can [take them](packages/content-mapper/README.md#paths-and-methods-from-the-routes).

## Agent skill

[`skills/action-controller-open-api`](skills/action-controller-open-api/SKILL.md) tells a coding agent (or you) how to add all of this to a Rails project: a frontend in the same repository or a separate one, VS Code, and the pitfalls of each. Copy the directory into your project's `.claude/skills/`.

## Document Generation

All schema files are collected and combined with route information to produce a complete OpenAPI 3.1 document. Every field of an operation is kept, and `operationId` is `items#show` unless you write one.

- `$defs` become `components/schemas`. Files that define the same schema under one name share it. Where the schemas differ, the later one is named after its action, such as `items.show.User`.
- An optional route segment is left out, so `(/:locale)/items` is `/items`, unless the schema declares its path parameter.
- An action with several routes has the first one. A route with several methods has an operation for each.
- An array in the query is written `ids[]`, since Rails reads one from `ids[]=1&ids[]=2`. Write `ids` in the schema file, as in `params[:ids]`. An object gets `"style": "deepObject"`, which is `filter[name]=a`. A parameter with another `style`, or `"explode": false`, is left as it is.

### Mountable Engine (development)

Mount the built-in engine to serve interactive API documentation via [Redoc](https://github.com/Redocly/redoc):

```ruby
# config/routes.rb
Rails.application.routes.draw do
  mount ActionController::OpenApi::DocumentPage::Engine, at: "/openapi"
end
```

This provides:

- `GET /openapi` — Redoc UI
- `GET /openapi/openapi.json` — OpenAPI JSON document

### Redoc's JavaScript

The page loads Redoc's JavaScript in the browser; nothing is needed of your application, API-only or not. In order of preference:

1. **Keep the default**: Redoc 2.5.4 from the jsDelivr CDN, with a hash. If the CDN ever serves another file, the browser refuses to run it.
2. **For another version from a CDN, set its hash too.** Without `redoc_js_integrity`, the browser runs whatever the CDN serves.

   ```ruby
   ActionController::OpenApi.configure do |config|
     config.redoc_js_source = "https://cdn.jsdelivr.net/npm/redoc@2.5.2/bundles/redoc.standalone.js"
     config.redoc_js_integrity = "sha384-..."
   end
   ```

   Take the hash from the npm package rather than from the CDN:

   ```bash
   npm pack redoc@2.5.2
   echo "sha384-$(tar -xzOf redoc-2.5.2.tgz package/bundles/redoc.standalone.js | openssl dgst -sha384 -binary | openssl base64 -A)"
   ```

3. **To not depend on a CDN**, because there is no network, a Content Security Policy forbids it, or visitors shouldn't contact a third party, put the file in `public/`:

   ```bash
   npm pack redoc@2.5.4
   tar -xzOf redoc-2.5.4.tgz package/bundles/redoc.standalone.js > public/redoc.standalone.js
   ```

   ```ruby
   config.redoc_js_source = "/redoc.standalone.js"
   ```

A hash or a copy protects against a file that is replaced later, not against a Redoc release that is itself malicious.

Only Redoc 2 works, not 3, so don't use a `latest` URL. The page also has an inline script, which a Content Security Policy must allow.

### Rake Task (static generation)

Generate static files for production hosting:

```bash
bin/rails action_controller_openapi:precompile
```

This outputs:

- `public/openapi/openapi.json` — The OpenAPI document
- `public/openapi/index.html` — Redoc HTML page with the spec embedded. It loads [Redoc's JavaScript](#redocs-javascript) as the engine's page does

Rails serves files in `public/` before it looks at routes. **If the engine is mounted at `/openapi` too, these files hide it and don't follow later edits.** Generate them only where you deploy, keep `public/openapi` out of Git, and delete it to see the engine again. The task warns about this.

### Extracting JSON Schema (for client type generation)

Extract the response or request body JSON Schema from a schema file, along with the `$defs` it needs, and pipe it to tools like [quicktype](https://quicktype.io/):

```bash
# Extract the response schema (defaults to first status code)
bin/rails 'action_controller_openapi:schema:response[items/show]'

# Specify a status code
bin/rails 'action_controller_openapi:schema:response[items/show,200]'

# Extract the requestBody schema
bin/rails 'action_controller_openapi:schema:request_body[items/create]'
```

Pipe to `quicktype` to generate TypeScript types:

```bash
bin/rails 'action_controller_openapi:schema:response[items/show]' | quicktype -l typescript -o item.ts --src-lang schema
bin/rails 'action_controller_openapi:schema:request_body[items/create]' | quicktype -l typescript -o create_item_params.ts --src-lang schema
```

## Testing

Use `assert_response_conforms_to_openapi_schema` to verify API responses match your OpenAPI schemas in tests. It works with both Minitest and RSpec.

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

```ruby
# in rails_helper.rb
require "action_controller/open_api/test_helper"

RSpec.configure do |config|
  config.include ActionController::OpenApi::TestHelper, type: :request
end

# in spec
RSpec.describe "Items API", type: :request do
  it "conforms to the OpenAPI schema" do
    get "/items/1"
    assert_response_conforms_to_openapi_schema
  end
end
```

For an RSpec-idiomatic matcher, require `action_controller/open_api/rspec` instead:

```ruby
# in rails_helper.rb
require "action_controller/open_api/rspec"

# in spec — auto-included for type: :request
RSpec.describe "Items API", type: :request do
  it "conforms to the OpenAPI schema" do
    get "/items/1"
    expect(response).to conform_to_openapi_schema
  end
end
```

## Development

After checking out the repo, run `bundle install` to install dependencies. Then, run `bundle exec rspec` to run the tests.

A dummy Rails app is available at `test/dummy/` for manual testing:

```bash
cd test/dummy
bundle exec rails server
```

## Contributing

Bug reports and pull requests are welcome on GitHub at https://github.com/fsubal/action_controller-open_api.

## License

The gem is available as open source under the terms of the [MIT License](https://opensource.org/licenses/MIT).
