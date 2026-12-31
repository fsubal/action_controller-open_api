# Upgrading

How to move an app to version 1.0.0 of the gem. [CHANGELOG.md](CHANGELOG.md) has every change with its reasons; this has what to do, in order.

| You have | Do |
| --- | --- |
| The gem from GitHub or a directory, from before 0.1.0 | All steps |
| 0.1.0 or 0.2.0 | Steps 1, 4, 5, 6, 8 and 9 |
| 0.3.0 or 0.3.1 | Steps 1, 4, 5, 6 and 9 |
| 0.4.0 | Steps 1, 5, 6 and 9. In step 5, only a partial named `_responses` is a change |
| 0.5.0 | Step 1. Nothing else has to change |

`Gemfile.lock` doesn't tell the first two rows apart, since the gem called itself 0.1.0 before its release too. You have one from before if your controllers call `openapi_params`, or your operations are in files such as `_show.schema.json`.

Run your tests first and keep the result, to compare with at the end. If you commit `public/openapi/openapi.json`, run `precompile` with the old version and commit that too, so that step 8 shows only what the upgrade changes.

## 1. Update the gem

It is on RubyGems, and needs Ruby 3.1 and Rails 7.0 or later:

```ruby
gem "action_controller-open_api", "~> 1.0"
```

```bash
bundle install
```

If your `Gemfile` allowed 1.0.0 already, run `bundle update --conservative action_controller-open_api` instead. Without `--conservative`, Bundler also updates what the gem shares with Rails, and you can't tell which update broke something.

A `path:` in the `Gemfile` takes whatever is in that directory. If the directory has moved on, the app has already changed versions without the rest of these steps.

If you use the npm package, update it to 0.4.0 or later at the same time.

## 2. Rename the schema files

`_show.schema.json` is now `show.schema.json`. A leading underscore means a [partial](README.md#share-schemas-between-files), so an operation in such a file is ignored: **its action is no longer validated**, with only a warning in the output.

From before 0.1.0 there are no partials, so every file with an underscore needs its new name:

```bash
find app/views -name '_*.schema.*' | while read -r file; do
  git mv "$file" "$(dirname "$file")/$(basename "$file" | sed 's/^_//')"
done
```

Do this only once, and before you add partials or `_responses.schema.yaml`.

## 3. Replace `openapi_params`

It mixed the path, the query and the body. Calling it now raises `NameError`. Find each call with `grep -rn openapi_params app lib`, and replace it by where the value comes from:

| The value is in | Write |
| --- | --- |
| The request body | `openapi_body_params[:title]` |
| The query | `openapi_query_params[:page]` |
| The path | `params[:id]` |

Both methods read the request itself, so they don't show what a `before_action` changes in `params`.

They also keep values that `openapi_params` dropped, such as an object whose `type` is `[object, "null"]`. Code that never received these now does.

## 4. Adapt what reads the validation errors

`e.validation_errors` has changed, and so has any response that renders it. Tell the clients that read it.

- `"details"` is gone, as it held the rejected values and the entire schema. If your own code needs it, read `e.unsafe_details`, but never render that
- `"pointer"` and `"type"` are new. Read these instead of the text of `"error"`
- Several missing properties give an entry each, instead of one that lists them

If you have a `rescue_from` for `ResponseValidationError`, it must `render`. The action's response is discarded first, so a handler that only logs sends an empty 500.

Without a `rescue_from`, `RequestValidationError` gives a 400 instead of a 500.

## 5. Declare every status

A response whose status the schema doesn't declare raises `ResponseValidationError`. It passed before 0.1.0. Expect this to break the most, through the `401` for those who aren't signed in.

Which responses are validated depends on what renders them, if you use `around_action :validate_by_openapi_schema!`:

| Rendered by | Validated |
| --- | --- |
| The action, also in a `rescue` of its own | Yes |
| A `before_action` declared after the `around_action` | Yes |
| A `before_action` declared before the `around_action` | No |
| A `rescue_from` | No |

Declare those that aren't validated too, for the document and the TypeScript client.

Put what a base controller renders in one file, which applies to its directory and below. See [Declare responses for many actions](README.md#declare-responses-for-many-actions).

```yaml
# app/views/api/_responses.schema.yaml
400:
  description: The request doesn't match the schema
401:
  description: Not signed in
```

These two have no `content`, so their bodies aren't checked. Add it when you know their shape.

**`check` in the next step can't find a missing `401`**, since it doesn't run your code. It only warns about a missing `400`. To find the others, look for `render` with a `status:` and for `head` in your controllers and their concerns, and have a request spec for each.

If `_responses` was the name of a partial, rename that partial.

## 6. Check the schema files

```bash
bin/rails action_controller_openapi:check
```

Fix every error. Expect `stale-document` until step 8. The [README](README.md#checking-schema-files) explains each. These come from the upgrade:

| In the schema files | Write instead |
| --- | --- |
| `nullable: true`, which is ignored | `type: [string, "null"]` |
| `minimum: 100` with `exclusiveMinimum: true` | `exclusiveMinimum: 100`, without `minimum`. The same goes for `maximum` |
| `\A` and `\z` in a `pattern` | `^` and `$`, which now match only at the ends |
| A `$ref` in place of a whole parameter, `requestBody`, response or media type | The object itself. Its `schema` can be a `$ref` |

Others may be old mistakes that nothing reported. A `path-parameter` error can be a bug in the controller as well: if the route has `{design_id}` and the action reads `params[:id]`, it finds nothing.

`check` doesn't report these:

- **A request without a body passes unless `requestBody` has `required: true`.** Before 0.1.0 it was validated as `{}`. Add it where the action needs a body
- **A body in a media type that the schema doesn't declare is mostly refused**, as is one without a `Content-Type`. Declare `application/x-www-form-urlencoded` or `multipart/form-data` if clients send forms. Two are still validated instead: JSON, against the schema of another JSON type or of a form, and a form, against that of another form type if the schema declares no JSON
- **A `400` that you declared already may not have the shape of a validation error.** If a `rescue_from` renders `e.validation_errors`, its entries are objects, while an action's own `400` may have strings in the same place. A response from `rescue_from` isn't validated, so nothing tells you. Declare both, such as `items: { type: [object, string] }`

## 7. Update the configuration

`config.redoc_js_source` no longer takes `:vendored` or `:cdn`. Remove the line for the default, Redoc 3 from a CDN, or see [Redoc's JavaScript](README.md#redocs-javascript) to host the file yourself. Redoc 2 doesn't work.

If a schema file has `security`, define what it refers to. The document left `security` out before 0.1.0 and has it now, so without this it refers to nothing, which `check` doesn't report:

```ruby
# config/initializers/openapi.rb
ActionController::OpenApi.configure do |config|
  config.security_schemes = {
    "bearerAuth" => { "type" => "http", "scheme" => "bearer" } # for security: [{ bearerAuth: [] }]
  }
end
```

## 8. Write the generated files again

If you commit them or deploy them:

```bash
bin/rails action_controller_openapi:precompile
bin/rails action_controller_openapi:routes # only for the TypeScript package
```

The document differs in more than its version. Anything that reads it, such as a code generator or the contract tests of another repository, may need changes:

| Before | Now | Since |
| --- | --- | --- |
| `"openapi": "3.0.3"` | `"openapi": "3.1.0"` | 0.1.0 |
| The path `/skus/*key` | `/skus/{key}` | 0.1.0 |
| The query parameter `ids`, for an array | `ids[]` | 0.1.0 |
| `"operationId": "api/v1/items#show"` | `"api_v1_items_show"` | 0.3.0 |
| No `tags`, unless the schema file has them | The controller's path, such as `api/v1/items` | 0.3.0 |

To keep an old `operationId`, write it in the schema file.

## 9. Check the result

```bash
bin/rails action_controller_openapi:check
```

It should have no errors now. Run your tests and compare them with those from before. Then add `check` to CI, so that renamed files and routes can't turn validation off unnoticed.

Tests can't show what they never request. Try each kind of error by hand or in a new spec: not signed in, not found, and an invalid body.
