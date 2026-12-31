# Contract first, with the frontend in another repository

Agree on the schema files, merge them before anything implements them, then build both sides at once. The frontend imports the real files from the first day, so it has no types to write by hand and no large swap at the end.

This assumes the schemas reach the frontend as in [api-only.md](api-only.md#two-repositories).

| Step | Rails | Frontend |
|---|---|---|
| 1. [Contract](#1-the-contract-pull-request) | A pull request with the schemas and routes only | Reviews it |
| 2. [Hand over](#2-hand-it-over) | Publishes a prerelease | Installs it |
| 3. Build | [Request specs, then the controller](#3-rails-the-specs-first) | [Screens and tests, against the examples](#3-frontend-against-the-examples) |
| 4. [Join](#4-join-the-two) | Deploys, publishes the release | Installs it, drops the mocks, tries the real API |

## 1. The contract pull request

It holds, for each action:

- The schema file, with **every status**, such as 401, 404 and 422, not just the 200. The frontend builds its error screens from these.
- `examples` for each status, and for the request body. They are the frontend's mocks.
- The route, and `config/openapi_routes.json` written again. The task needs no controller.
- An empty controller, `class UsersController < ApplicationController; end`. Without one, a request is a 500 (`uninitialized constant`); with one, a 404.

Nothing runs these schemas yet, and **`routes:check` doesn't read what is in them**: a misspelt `reponses:` passes. `check` (version 0.5.0 or later of the gem) finds that, but not examples that don't fit their schema. Run it, and lint the generated document in CI:

```yaml
# redocly.yaml
extends: [spec]
rules:
  no-invalid-media-type-examples: error
```

```sh
bin/rails action_controller_openapi:routes:check
bin/rails action_controller_openapi:check
bin/rails action_controller_openapi:export   # fails on broken YAML or a missing partial
npx @redocly/cli lint tmp/openapi/openapi.json
```

- The linter reports unknown keys, `nullable`, and examples that don't fit their schema.
- Stop at the first failure. When `export` fails, the `openapi.json` of an earlier run may still be there to be linted.
- An action with no route is left out of the document, so the linter never sees it. `routes:check` only warns: `no route leads to users#show`.
- `export` needs version 0.3.0 or later of the gem. Before that, `precompile` writes the document to `public/openapi/`, which must not be deployed if the API isn't public.
- The linter sends usage data unless `REDOCLY_TELEMETRY=off`.

## 2. Hand it over

Merge the contract, then publish it as a prerelease:

```sh
NPM_PACKAGE_NAME=@acme/api-schemas NPM_PACKAGE_VERSION=1.3.0-rc.1 bin/rails action_controller_openapi:export
npm publish ./tmp/openapi --tag next   # npm before 11 makes it `latest` without the tag
```

The frontend installs that exact version: a range such as `^1.2.0` doesn't take a prerelease.

Without a registry, hand over the [exported directory](api-only.md#as-a-directory), or use a commit as a dependency. For the latter, npm takes only what `files` lists in [the `package.json` at the Rails root](api-only.md#without-exporting), though it fetches the whole repository to do so:

```sh
npm install "git+ssh://git@github.com/acme/api.git#<commit>"
```

Pin a commit, not a branch. An unmerged contract's commit works too, but may still change.

### When the frontend can't wait

Write a draft **as a schema file, not as TypeScript types**, in the layout it will have:

```
web/api/app/views/users/show.schema.yaml
```

```ts
// src/api/users.ts, the only file that imports the schema
import usersShow from "../../api/app/views/users/show.schema.yaml";
import { fromOperation } from "./client";

export const getUser = fromOperation("/users/{id}", "GET", usersShow);
```

Then open the contract pull request with that same file, so there is one contract to discuss rather than two. When it is merged:

1. Install the package, change the import, and delete the draft.
2. Change the call to `fromOperation(usersShow)`. **The path and method you write are never checked against the routes**, so leaving them hides a wrong one.
3. Run `tsc`. Where the draft and the contract differ in what the code uses, it is an error.

## 3. Rails: the specs first

Write a request spec for each status, before the action:

```ruby
it "returns the user" do
  user = User.create!(name: "Alice", role: "member")
  get "/users/#{user.id}"
  expect(response).to have_http_status(:ok)
  expect(response).to conform_to_openapi_schema
  expect(response.parsed_body["name"]).to eq "Alice"
end

it "has a 404" do
  get "/users/0"
  expect(response).to have_http_status(:not_found)
  expect(response).to conform_to_openapi_schema
end
```

- Check the status and the values as well. Any declared response conforms, so a 404 does where you meant the 200, and so does another user's data.
- Until the action exists they fail, with `The action 'show' could not be found` or, with `show_exceptions = :rescuable`, with Rails' 404 page: `the response is text/html, which the schema does not declare`. An unimplemented action has status 404 too, so for the second spec it is `conform_to_openapi_schema` that fails.
- To merge specs before the code, mark them `pending`, not `skip`. A pending spec fails once it passes, so the mark can't be forgotten.
- `conform_to_openapi_schema` looks at the response only. The request is checked where the controller validates it, as in [Validate in Rails](../SKILL.md#validate-in-rails). Add a spec that sends an invalid body and expects the 400.
- **Don't edit the schema to make a spec pass.** If it is wrong, [change the contract](#when-the-contract-must-change).

## 3. Frontend: against the examples

Importing `examples` needs version 0.3.0 or later of the npm package. For a test, give the client a `fetch`:

```ts
import usersShow, { examples } from "@acme/api-schemas/app/views/users/show.schema.yaml";

const { fromOperation } = createClient({
  baseUrl: "http://api.test",
  fetch: async () => Response.json(examples.responses[404].default, { status: 404 }),
});
```

To work on screens in the browser, [MSW](https://mswjs.io/) can answer with them, at the contract's own path:

```ts
import { http, HttpResponse } from "msw";

const url = (path: string) => API_ORIGIN + path.replace(/\{(\w+)\}/g, ":$1"); // {id} is :id in MSW

export const handlers = [
  http.get(url(usersShow.route.path), () => HttpResponse.json(examples.responses[200].admin)),
];
```

- Mock each declared status, not just the 200.
- Take the data from `examples` rather than writing it. When the contract changes, the mocks change with it, and `tsc` finds the code that no longer fits.
- `route` is missing where several routes fit the schema. Write the path there.
- Keep the mocks out of the production build.

## When the contract must change

Building it will show what the contract got wrong. Change it in a pull request of its own, reviewed by both sides, and publish the next prerelease (`rc.2`). The frontend installs it and fixes what `tsc` reports.

Until the release, any change is allowed. After it, follow the rules for versions and the order of deployment in [api-only.md](api-only.md#two-repositories).

## 4. Join the two

**An operation in the package is agreed on, not deployed.** A release may hold others that are still being built. Deploy the API first, or keep the screens that call it behind a flag.

Check each:

1. Every operation that the frontend calls has a request spec with `conform_to_openapi_schema`, and none is `pending`.
2. The frontend depends on the release, not on a prerelease or a commit.
3. No draft is left, nor a `fromOperation` with a path that the routes could give.
4. `tsc --noEmit --runExternalCode` passes.
5. The screens work with the mocks off, against the deployed API: the errors too. Types and mocks can't show a missing CORS header, a wrong origin, or a 401 from a proxy.
