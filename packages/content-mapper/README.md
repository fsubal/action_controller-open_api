# action-controller-open-api

Import the operation schemas of [action_controller-open_api](https://github.com/fsubal/action_controller-open_api) from TypeScript, typed, with no code generation. The package is a [content mapper](https://github.com/microsoft/TypeScript/blob/main/docs/content_mappers/impl_content_mappers.md) for TypeScript 7.1 and a small typed `fetch` client.

```sh
npm install action-controller-open-api
npm install -D typescript@^7.1.2
```

It needs Node 22.18 or later.

```ts
// app/frontend/api.ts
import { createClient } from "action-controller-open-api/client";

export const { fromOperation } = createClient({
  // baseUrl, fetch: optional
  headers: () => ({ "X-CSRF-Token": document.querySelector<HTMLMetaElement>("meta[name=csrf-token]")?.content ?? "" }),
});
```

```ts
import usersShow, { type Responses } from "../views/users/show.schema.yaml";
import { fromOperation } from "./api";

export const getUserById = fromOperation("/users/{id}", "GET", usersShow);

const res = await getUserById({ path: { id: 2 } });
if (res.ok) res.data.name; // the 200 response
else if (res.status === 404) res.data.message; // the 404 response
```

A schema file doesn't know its path or method, so you write them, or [take them from your routes](#paths-and-methods-from-the-routes). A `{name}` that isn't a path parameter of the schema, or a parameter the path lacks, is a type error. A method and path you write are not checked against your routes.

## Paths and methods from the routes

The gem can write the paths and methods of every schema file to `config/openapi_routes.json`:

```sh
bin/rails action_controller_openapi:routes
```

The operation is then enough:

```ts
export const getUserById = fromOperation(usersShow); // GET /users/{id}
```

Commit the file, and run the task again when you change a route or add, rename or remove a schema file. To have CI notice when that was forgotten:

```sh
bin/rails action_controller_openapi:routes:check
```

It writes nothing, names what differs and fails. A route that the task skips is a warning here too, not a failure.

- An operation the file lacks is a type error (`Property 'route' is missing`), as is a route whose `{names}` aren't the schema's path parameters. The three-argument form still works, and ignores the file.
- Of an action's several routes, the one whose `{names}` are the schema's path parameters is taken: `/items` rather than `/users/{user_id}/items` for a schema without `user_id`. Where more than one fits, such as `/items` and `/v2/items`, the operation alone is a type error that names them, and you write the path and method. `PUT` is left out where `PATCH` has the same path, as `resources` makes both.
- The task skips, with a warning, an action with no route, a route with an optional or glob segment, and one without a method, as `via: :all` makes.
- Only the application's own routes are read. An action that is routed inside a mounted engine is skipped as one with no route. For it, write the path, with the engine's mount point, and the method.
- A route's constraints are not in the file. For one with `subdomain: "api"`, make a client with that `baseUrl`.
- The file is looked for in each directory above the schema file, nearest first. `usersShow.route` has what was found, or `usersShow.candidates` where several routes fit.
- An editor and `tsc --watch` follow the file when it is in, or above, the directory of the tsconfig, as do Vite, Vitest and webpack wherever it is. Restart the others when they are watching.
- `tsc --watch` ignores a `config` directory near the filesystem's root, such as `/app/config` in a container, unless the tsconfig's `include` covers it. Restart it there.

## Results and errors

A call resolves with any response the schema declares, as a union told apart by `status` or `ok`. Each member has `ok`, `status`, `data` and `response`. `4XX` and `default` stand for the statuses with no key of their own.

It rejects when `fetch` does, and with an `UnexpectedStatusError` for a status the schema doesn't declare.

Where a thrown error suits better, as with React Query, use `unwrap`. An endpoint's `isError` then gives the caught `unknown` its types:

```ts
import { unwrap } from "action-controller-open-api/client";

try {
  const user = await unwrap(getUserById({ path: { id: 2 } }));
} catch (error) {
  if (getUserById.isError(error) && error.status === 404) error.data.message;
}
```

The client doesn't validate responses at run time. The gem does that, where you enable it.

## Setup

```jsonc
// tsconfig.json
{
  "compilerOptions": { "module": "esnext", "moduleResolution": "bundler", "strict": true },
  "contentMappers": [{ "package": "action-controller-open-api" }],
  "include": ["app/frontend"]
}
```

```sh
tsc --noEmit --runExternalCode   # content mappers require the flag
```

In VS Code, install the TypeScript 7 extension (`TypeScriptTeam.native-preview`), trust the workspace, and set:

```jsonc
// .vscode/settings.json
{
  "js/ts.experimental.useTsgo": true,
  "js/ts.tsdk.path": "./node_modules/typescript"
}
```

```ts
// vite.config.ts, for Vite and Vitest
import contentMapper from "action-controller-open-api/vite";

export default { plugins: [contentMapper()] };
```

There is an entry for each other host too: `/esbuild` (also for `Bun.build`), `/webpack`, `/turbopack`, `/next`, `/jest`, and `/register` for `node --import` and `bun --preload`. [content-mapper-starter](https://github.com/colinhacks/content-mapper-starter#setup-for-the-people-who-use-your-mapper) shows how each is set up.

## Which files

`.schema.yaml`, `.schema.yml` and `.schema.jsonc`. TypeScript lets no mapper claim a file that ends in `.json`, so rename a `.schema.json` to `.schema.jsonc`; the gem reads both.

## What a module exports

- Types: `PathParams`, `Query`, `HeaderParams`, `Body`, `Responses` (by status) and `Schemas` (the file's `$defs`)
- By default: the names of the parameters, the body's content type and how to read each response. The schema itself stays out of your bundle.
- `examples`: the examples of the body and the responses, [for your tests](#examples-in-tests). A production build drops them where nothing imports them.

Schemas are read as the gem reads them:

- They are OpenAPI 3.1, so a nullable string is `type: [string, "null"]`. OpenAPI 3.0's `nullable` is ignored.
- `$ref` resolves `#/$defs/<name>` and [partials](#partials) inside a schema. Any other is an error in the file.
- YAML is 1.1, so an unquoted `yes` or `off` is a boolean, but as a key it is the string as written (`no: { type: integer }`). Aliases and unquoted dates, which the gem refuses, are errors.
- The body is `application/json`, or else `multipart/form-data`, where a `format: binary` string is a `Blob`.
- JSON responses are parsed and other content is a `Blob`. A status that declares both has a union of the two, read by the response's content type. Ask for the other content with `options.headers.Accept`.
- A definition with a file in it has a second type for forms, `Schemas["<name>Form"]`.
- A response with no `content` has `undefined` data and an unread `response`.
- A keyword with no counterpart in types is ignored.

Queries and forms are written the way Rails reads them: `ids[]=1&ids[]=2`, `filter[name]=a`.

## Examples in tests

The examples you write for the documentation are values you can import, with the types of their schemas:

```yaml
# app/views/users/show.schema.yaml
responses:
  200:
    content:
      application/json:
        schema: { $ref: "./_user.schema.yaml" }
        examples:
          admin: { value: { id: 1, name: Alice, role: admin } }
  404:
    content:
      application/json:
        schema: { $ref: "#/$defs/Error" }
        example: { message: Not found }
```

```ts
import usersShow, { examples } from "../views/users/show.schema.yaml";

const { fromOperation } = createClient({
  baseUrl: "http://test",
  fetch: async () => Response.json(examples.responses[200].admin),
});
const res = await fromOperation(usersShow)({ path: { id: 1 } });

render(<UserCard user={examples.responses[200].admin} />);
```

- `examples.responses[<status>].<name>` has those of a response, and `examples.body.<name>` those of the request body.
- An `example` is named `default`. Where the content has neither `examples` nor `example`, the list in its schema's own `examples` is taken, by index: `examples.responses[200][0]`.
- A partial's `examples` are a list, as in the schema: `import { examples } from "../views/users/_user.schema.yaml"`, then `examples[0]`. A file that refers to the partial, or to a definition in `$defs`, doesn't take over its examples.
- An example that doesn't fit its schema's type is an error from `tsc`, where the example is written. So is a property the schema doesn't name, though the gem's validation allows one. What types can't tell, such as a `minimum`, isn't checked.
- An example has its schema's type, not that of its own value: an optional property may be `undefined`, even where the example has it.
- Only JSON responses have examples, and only the body's content type that the client sends. A file in a form's example is a string. Those of parameters, and an `externalValue`, are left out.

## Partials

A schema file with a leading underscore is a [partial](https://github.com/fsubal/action_controller-open_api#share-schemas-between-files), a schema that others refer to with `$ref: "./_user.schema.yaml"`. It needs version 0.2.0 or later of both the gem and the npm package. You can import its type too:

```ts
import type { Schema as User } from "../views/users/_user.schema.yaml";
```

- It exports types: `Schema`, `SchemaForm` (the same schema in a multipart form, where a file is a `Blob`) and `Schemas` (its `$defs`). Its one value is [`examples`](#examples-in-tests), where it has any.
- It must be a `.schema.yaml`, `.schema.yml` or `.schema.jsonc`, though the gem also reads `.schema.json`.
- An operation's module refers to it with an `import type`, so an editor and `tsc --watch` follow its changes, and nothing of it is in your bundle.
- It must be in the same `app/views` as the file that refers to it. In any other view path only the gem checks this.
- Where the partial doesn't exist, tsc reports `Cannot find module './_user.schema.yaml'` at the top of the file that refers to it. A bundler doesn't notice, and the gem raises when it reads the operation.

## Common responses

The responses in [`_responses.schema.yaml`](https://github.com/fsubal/action_controller-open_api#declare-responses-for-many-actions) belong to every operation in its directory and below, so `fromOperation` has them too. It needs version 0.5.0 or later of the gem and 0.4.0 or later of the npm package: update both together, as an older one ignores the file.

- The file must be a `.schema.yaml`, `.schema.yml` or `.schema.jsonc`.
- You can import its `Responses`, and its `examples` as those of an operation: `examples.responses[401]`. An operation's own `examples` leave them out.
- Vite, Vitest and webpack follow its changes. So does tsc where `app/views` is in, or above, the directory of the tsconfig. Elsewhere, restart `tsc --watch` and the editor.
- Outside of an `app/views`, it is looked for in all directories above, and Vite may need a restart to notice a new one.

## Limits

- With `module: nodenext`, the `package.json` nearest the views needs `"type": "module"`. Without it TypeScript takes the schema files for CommonJS, and the default import is the whole module. `moduleResolution: bundler` has no such need.
- Go to definition doesn't reach into a schema file.
- `readOnly` and `writeOnly` don't change the types.

## Versions

The package stays at 0.x, as content mappers are new in TypeScript, and a change there may need one here. Until 1.0.0, a new minor version may have breaking changes, and a patch version has none, so `^0.4.0` is safe. [CHANGELOG.md](https://github.com/fsubal/action_controller-open_api/blob/main/packages/content-mapper/CHANGELOG.md) marks them.

Version 0.4.0 and later read the `config/openapi_routes.json` of every 1.x version of the gem. A feature that both sides need, such as a new kind of schema file, names the versions that have it.

## Development

```sh
npm ci && npm ci --prefix example
npm test
```

`src/kit/`, and the tests of it, come from [content-mapper-starter](https://github.com/colinhacks/content-mapper-starter) at `afda846`, under its [MIT license](./LICENSE). The kit is unchanged, so a newer one can be copied over it; `src/server.ts` repeats its `server.ts` with an `openProject` and mappings of its own, and needs the same changes. `src/vite.ts` and `src/webpack.ts` wrap the kit's, to name the routes file as a dependency. `spec/fixtures/schema_files` in the repository's root is read by the gem's specs and by this package's tests, which keeps the two readings the same.
