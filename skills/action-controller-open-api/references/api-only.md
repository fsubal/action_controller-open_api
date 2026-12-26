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
| Two repositories, both yours | [Export the schemas](#two-repositories), as an npm package or a directory |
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

`export` writes everything the frontend needs to one directory, in the layout above (version 0.3.0 or later of the gem):

```sh
bin/rails action_controller_openapi:export                  # to tmp/openapi
bin/rails 'action_controller_openapi:export[dist/schemas]'  # or elsewhere, from the Rails root
```

```
tmp/openapi/
├── app/views/users/show.schema.yaml   # every schema file and partial, as written
├── config/openapi_routes.json         # from the routes as they are now, not a copy of the committed file
├── openapi.json                       # the whole document
└── index.html                         # the same as a page
```

- It refuses a directory with something in it, so that no deleted schema stays behind. Delete the last export first.
- It fails, and writes nothing, where the file of a routed action can't be read. Read its warnings too: an action with no route is left out of the routes and the document.
- Don't export to `public/`, which Rails serves.
- To hand over only some controllers, such as a public API, define a [document](../SKILL.md#the-documentation-page) and set `DOCUMENT=public`. The export then has its schema files, their routes and the partials they refer to.

### As an npm package

With both of these set, the directory also gets a `package.json`:

```sh
NPM_PACKAGE_NAME=@acme/api-schemas NPM_PACKAGE_VERSION=1.3.0 bin/rails action_controller_openapi:export
npm publish ./tmp/openapi
```

```ts
import usersShow from "@acme/api-schemas/app/views/users/show.schema.yaml";
```

- Schemas describe internals: publish to a private registry, and look at `npm pack --dry-run ./tmp/openapi` first. On npmjs.com a name without a scope (`@acme/`) is always public.
- For more fields, such as the `repository` that GitHub Packages links to, run `npm pkg set` in the directory before publishing. Add no `exports`, or make sure it lets these paths through.
- The version is a contract. Removing a response property or adding a required parameter is a major change. Deploy an addition on the API before the frontend that uses it; for a removal, the frontend first.

### As a directory

Any way of copying it works, with no registry: put it anywhere in the frontend, such as `vendor/api-schemas/`, and import by relative path.

- **An artifact of CI expires**, after 90 days at most on a public GitHub repository. It suits trying a pull request. For a version that the frontend keeps, attach an archive to a GitHub release, or commit the copy.
- Replace the whole directory rather than copying over it, or deleted schemas remain.

### In CI

```yaml
- run: bin/rails action_controller_openapi:export
  env:
    NPM_PACKAGE_NAME: "@acme/api-schemas" # these two for npm only
    NPM_PACKAGE_VERSION: ${{ inputs.version }}
- run: npm publish ./tmp/openapi
# or, as a directory:
- uses: actions/upload-artifact@v7
  with: { name: api-schemas, path: tmp/openapi }
```

### Without exporting

A Git dependency needs no build. It takes this `package.json` at the root of the Rails repository, and the committed `config/openapi_routes.json`, so keep `routes:check` in CI:

```json
{
  "name": "@acme/api-schemas",
  "version": "1.0.0",
  "files": ["app/views/**/*.schema.*", "config/openapi_routes.json"]
}
```

A Git submodule works too. It brings the whole Rails repository, and every CI and hosting clone must fetch it.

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

For iOS and Android apps, see [mobile.md](mobile.md).

Generate a document and use any OpenAPI tool on it. The frontend then needs neither TypeScript 7 nor any setup of its editor:

```sh
bin/rails action_controller_openapi:export   # tmp/openapi/openapi.json
npx openapi-typescript tmp/openapi/openapi.json -o src/api.d.ts
```

- `precompile` writes the same document to `public/openapi/`, and **anything in `public/` is served**. Use it only for a public API.
- `index.html` loads Redoc from a CDN; see [The documentation page](../SKILL.md#the-documentation-page). The JSON needs nothing of the kind.
- `openapi-typescript` needs TypeScript 5 as a peer, which such a frontend usually has.
- The types are now a copy. Regenerate them in CI, and fail on a diff.

## Keeping the two honest

Nothing at run time on the frontend checks a response against its type. What makes the types true is the API's own request specs with `conform_to_openapi_schema`, so require one for each action the frontend uses.
