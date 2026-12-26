# iOS and Android apps

An app gets a client generated from `openapi.json`. It needs neither the npm package nor the schema files themselves. Two things differ from a web frontend, and most of this page follows from them:

- **Types are checked at run time.** Swift and Kotlin decode JSON into the types, so one property that doesn't fit fails the whole response.
- **Released apps stay in use.** Nobody can fix the copy on a user's phone, so the API must keep serving clients generated months ago.

This was tried in December 2026 with [Swift OpenAPI Generator](https://github.com/apple/swift-openapi-generator) 1.10.4 and [OpenAPI Generator](https://openapi-generator.tech/) 7.29.0. Other versions may differ: look at the generated code. The names below need version 0.3.0 or later of the gem; before, set `operationId` in each schema file.

## Write schemas that both decode

| Rails sends | Write | Otherwise |
|---|---|---|
| An `id`, or any bigint | `{ type: integer, format: int64 }` | Kotlin has a 32-bit `Int`, which fails above 2147483647 |
| A time | `{ type: string, format: date-time }` | A plain string. For iOS, also [set the date format](#ios) |
| A decimal | `{ type: string }` | Rails writes `BigDecimal` as `"1.5"`, so `type: number` doesn't fit |
| A string or number, or null | `type: [string, "null"]` | |
| An object, or null | [A partial that allows null](#an-object-or-null) | On iOS **the property disappears** |
| One of some values | See [enums](#values-that-may-be-added) | A new value breaks released apps |

- **Make partials of objects.** `orders/_order.schema.yaml` becomes `OrdersOrder` everywhere. An inline object gets a name from where it is, such as `OrdersIndex200Response`, and one type for each place.
- **List `required`.** What isn't in it is optional in the app, and has to be unwrapped wherever it is used.
- Generated code can't tell a missing key from null, nor send a null on purpose: Swift leaves the key out (`{"quantity": 2}`, with no `note`). Don't make a `PATCH` with `note: null` the only way to clear a value. Accept `""`, or give it an endpoint of its own.

### An object, or null

```yaml
# app/views/orders/_coupon.schema.yaml
type: [object, "null"]
required: [code]
properties: { code: { type: string } }
```

Refer to it with a plain `$ref`. For `anyOf: [{ $ref: … }, { type: "null" }]`, and for `oneOf`, Swift OpenAPI Generator only warns `Schema "null" is not supported … skipping` and leaves the property out.

### Values that may be added

With `enum`, an app that receives a value it doesn't know fails to decode the response. Decide for each one:

- **It will never change**: `enum`.
- **It may grow**, like most statuses: a string, with the known values for people and for [oasdiff](#keep-released-apps-working).

  ```yaml
  status: { type: string, x-extensible-enum: [paid, shipped] }
  ```

  The price is that it is a `string` in TypeScript too, and that the gem doesn't check the value, so test it in the request spec.
- **Don't use `anyOf: [{ type: string, enum: […] }, { type: string }]`**, which Swift OpenAPI Generator recommends, if there is an Android app. OpenAPI Generator makes an empty class of it by default, and the value is lost.

A `oneOf` with a `discriminator` has the same problem with a new type, on both. Agree that the app must be updated first, or send new types only to clients that ask for them.

## Generate

Hand over `openapi.json` from [`export`](api-only.md#two-repositories), and commit it in the app's repository. The diff then shows what changed, and the app builds without Rails. With several documents, `DOCUMENT=mobile` limits it to the controllers that the app uses.

The document is OpenAPI 3.1. Of `GET /orders/{id}`, both make `ordersShow`. For another name, write `operationId` in the schema file. `quicktype` with `schema:response` makes types for one action at a time, so it suits a trial rather than an app.

### iOS

Swift OpenAPI Generator, by Apple, as a plugin of the Swift package:

```yaml
# openapi-generator-config.yaml
generate: [types, client]
namingStrategy: idiomatic # ordersShow; by default, orders_show
nameOverrides:
  "ids[]": ids # each array in the query; otherwise ids_lbrack__rbrack_
```

```swift
let client = Client(
    serverURL: URL(string: "https://api.example.com")!, // the origin alone: /api/v1 is already in the paths
    configuration: .init(dateTranscoder: .iso8601WithFractionalSeconds),
    transport: URLSessionTransport()
)
let order = try await client.ordersShow(path: .init(id: 1)).ok.body.json
```

- **`iso8601WithFractionalSeconds` is required.** Rails writes `2026-01-02T03:04:05.000Z`, and the default fails on the `.000`: `Expected date string to be ISO8601-formatted`.
- It fails on a time *without* a fraction, in turn. Don't mix in `created_at.iso8601` in a view; that is `iso8601(3)`.
- Tokens go in a `ClientMiddleware`. The generator ignores `security`.

### Android

OpenAPI Generator, with its Gradle plugin or its command:

```sh
openapi-generator-cli generate -i openapi.json -g kotlin -o api-client \
  --additional-properties=library=jvm-retrofit2,serializationLibrary=kotlinx_serialization,useCoroutines=true,enumUnknownDefaultCase=true,generateOneOfAnyOfWrappers=true
```

- `enumUnknownDefaultCase` decodes an unknown value of an `enum` to `unknown_default_open_api`. How well depends on the [`serializationLibrary`](https://openapi-generator.tech/docs/generators/kotlin). It is no reason to add values to an `enum` if there is an iOS app too.
- `generateOneOfAnyOfWrappers` is for `oneOf`. Without it, the class for a `oneOf` has the properties of all its members, each required.
- `jvm-retrofit2` sends an object in the query as one `filter=…`, which Rails doesn't read as `filter[status]=paid`. Declare the parameters one by one, or use `jvm-okhttp4`.
- Each controller is a class, such as `OrdersApi`, from the document's `tags`.
- It warns that its support for OpenAPI 3.1 is in beta.

## Keep released apps working

Compare the document not only with `main` but with **the one that each app version still in use was generated from**. Keep a copy of `openapi.json` for each in the Rails repository, when the app is released, and delete it once that version can't be used any more:

```
contracts/ios-3.2.json
contracts/android-3.1.json
```

[oasdiff](https://github.com/oasdiff/oasdiff) finds what breaks them:

```sh
rm -rf tmp/openapi && bin/rails action_controller_openapi:export || exit 1
for released in contracts/*.json; do
  oasdiff breaking --fail-on ERR "$released" tmp/openapi/openapi.json || exit 1
done
```

| Change | Released apps |
|---|---|
| Add a property to a response, or an action | Work |
| Add a value to an `x-extensible-enum` | Work, if they handle unknown values |
| Add a value to an `enum` in a response | **Fail to decode** |
| Remove a required property from a response, make it optional, or let it be null | **Fail to decode** |
| Require a new parameter or property in a request | **Get a 400** |

For a change that breaks them, add the new property beside the old one, or a new version of the action, and remove the old when no released version uses it. Have a way to make old versions ask for an update before the first release; it can't be added to them later.

## Check

1. Each action that the app calls has a request spec with `conform_to_openapi_schema`. **This matters more than for the web**: what doesn't fit its schema doesn't decode, and the fix has to come from the API.
2. The generators print no warning about a skipped schema, and no generated class is empty.
3. A real response of each action decodes in the app, with a time, a null and an id above 2147483647 in it.
4. oasdiff passes against the version of the app in the store.
