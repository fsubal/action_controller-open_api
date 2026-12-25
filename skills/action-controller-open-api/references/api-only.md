# API-only Rails with a separate frontend

The gem works with `ActionController::API`, and `app/views` holds schema files even where nothing renders a view. The question is how the frontend gets them.

A content mapper reads **files on disk, not URLs**, so they must be there when `tsc`, the editor and the bundler run. Whatever the way, keep the layout: routes are keyed by the path from the Rails root, and looked up in the nearest directory above the schema that has a `config/openapi_routes.json`.

```
<anywhere>/app/views/users/show.schema.yaml
<anywhere>/config/openapi_routes.json
```

## Choose

| Situation | Way |
|---|---|
| One repository, `api/` and `web/` | [Import across directories](#one-repository) |
| Two repositories, both yours | [Publish the schemas as an npm package](#two-repositories) |
| The frontend can't use TypeScript 7.1, isn't TypeScript, or belongs to others | [Generate from the OpenAPI document](#without-the-content-mapper) |

## One repository

```ts
import usersShow from "../../api/app/views/users/show.schema.yaml";
```

Set up `web/` as in SKILL.md; `api/` needs no `package.json`. Then:

- With `module: nodenext`, the `package.json` nearest the schemas needs `"type": "module"`. `moduleResolution: bundler` avoids this.
- A frontend host that builds only `web/` (a "root directory" setting) or a Docker context of `web/` leaves out `../api`. Include it.
- Start the web job in CI for changes to `api/app/views/**/*.schema.*` and `api/config/openapi_routes.json` too.

## Two repositories

Publish from the Rails repository, with this `package.json` at its root:

```json
{
  "name": "@acme/api-schemas",
  "version": "1.0.0",
  "files": ["app/views/**/*.schema.*", "config/openapi_routes.json"]
}
```

```ts
import usersShow from "@acme/api-schemas/app/views/users/show.schema.yaml";
```

- Add no `exports` field, or make sure it lets these paths through.
- Schemas describe internals: publish to a private registry, and look at `npm pack --dry-run` first.
- If the Rails root already has a `package.json` for something else, copy the two paths into a staging directory and publish that.
- In the publishing job, run `bin/rails action_controller_openapi:routes:check` first, or a stale path goes out in the package.
- The version is a contract. Removing a response property or adding a required parameter is a major change. Deploy an addition on the API before the frontend that uses it; for a removal, the frontend first.

A Git submodule, or a script that copies the files at a pinned commit, works too and needs no registry. Put them under one directory (`api/app/views/…`, `api/config/…`) so the layout holds. A submodule brings the whole Rails repository, and every CI and hosting clone must fetch it.

To give the frontend schemas that Rails doesn't implement yet, see [contract-first.md](contract-first.md).

## The client

```ts
import { createClient } from "action-controller-open-api/client";

export const { fromOperation } = createClient({
  baseUrl: import.meta.env.VITE_API_ORIGIN, // the origin alone: /api/v1 is already in the routes
  headers: async () => ({ Authorization: `Bearer ${await getToken()}` }),
});
```

For cookies instead of a token, `credentials` goes in through `fetch`; there is no option for it:

```ts
createClient({
  baseUrl,
  fetch: (input, init) => fetch(input, { ...init, credentials: "include" }),
});
```

Then, in Rails:

- **CORS** (`rack-cors`): allow the frontend's origin, the methods used, and the `Content-Type` and `Authorization` headers. A JSON body or an `Authorization` header causes a preflight. With cookies, set `credentials: true`; the origin can't be `*` then. In development, a proxy in the frontend's dev server avoids CORS.
- **Cookies**: `api_only` leaves out the session middleware and CSRF protection. Cookies across sites also need `SameSite=None; Secure`, and then CSRF protection is yours to add.
- Declare the 401, or signed-out users get an `UnexpectedStatusError` in place of a result.
- On a server (Next.js, SSR), `baseUrl` is required: `fetch` there takes no relative URL.

## Without the content mapper

Generate a document and use any OpenAPI tool on it. The frontend then needs neither TypeScript 7 nor any setup of its editor:

```sh
bin/rails action_controller_openapi:precompile   # public/openapi/openapi.json
npx openapi-typescript openapi.json -o src/api.d.ts
```

- It also writes `public/openapi/index.html`, and **anything in `public/` is served**. If the API isn't public, run this in CI, keep the JSON as an artifact, and don't deploy the directory.
- That page loads Redoc from a CDN; see [The documentation page](../SKILL.md#the-documentation-page). The JSON needs nothing of the kind.
- `openapi-typescript` needs TypeScript 5 as a peer, which such a frontend usually has.
- The types are now a copy. Regenerate them in CI, and fail on a diff.

## Keeping the two honest

Nothing at run time on the frontend checks a response against its type. What makes the types true is the API's own request specs with `conform_to_openapi_schema`, so require one for each action the frontend uses.
