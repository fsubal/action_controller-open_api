# Frontend inside the Rails repository

`package.json` and `tsconfig.json` are at the Rails root, and the frontend imports from `app/views` by relative path.

## The client

```ts
// app/frontend/api.ts (vite_ruby) or app/javascript/api.ts (jsbundling-rails)
import { createClient } from "action-controller-open-api/client";

export const { fromOperation } = createClient({
  headers: () => ({
    "X-CSRF-Token": document.querySelector<HTMLMetaElement>("meta[name=csrf-token]")?.content ?? "",
  }),
});
```

- No `baseUrl`: requests go to the same origin, with the session cookie.
- Keep `headers` a function. A token read once goes stale when Turbo replaces the page or the session is reset, and Rails answers 422.
- The client sends `Accept: application/json` where the schema has a JSON response, so one action can serve both with `respond_to`. The schema describes the JSON only; see [below](#actions-that-also-serve-html).
- If a `before_action` redirects to a sign-in page, `fetch` follows it and gets HTML with status 200, and parsing the JSON fails. Answer JSON requests with a 401, and declare it.
- If the app is mounted under a prefix (`relative_url_root`), the routes file doesn't have it: pass it as `baseUrl`.

## Actions that also serve HTML

`validate_by_openapi_schema!` checks JSON against the `application/json` schema. For anything else:

- **HTML responses** pass when the client asked for HTML, as a browser does. HTML in reply to `Accept: application/json` or `*/*` (the default of `fetch` and curl) raises, since the action may be returning it by mistake.
- **Redirects and other statuses of the page** needn't be declared either, by the same rule. A redirect in reply to a JSON request raises.
- **HTML form posts** raise `RequestValidationError` unless the schema declares them. Declare the type the form sends; a form type may have a schema of its own, which is then checked, with numbers and booleans (`true`, `false`) converted from strings. The client goes on sending JSON.

  ```yaml
  requestBody:
    content:
      application/json:
        schema: { $ref: "#/$defs/UserParams" }
      application/x-www-form-urlencoded: {}
  ```

- **`conform_to_openapi_schema`** ignores what was requested and fails on any undeclared type or status, so use it on the JSON response: `get "/users/1", as: :json`, or an `Accept` header.
- Don't declare `text/html` in a response only to silence an error: `data` in TypeScript then becomes a union with `Blob`.

## vite_ruby

```ts
// vite.config.ts
import contentMapper from "action-controller-open-api/vite";
import { defineConfig } from "vite";
import RubyPlugin from "vite-plugin-ruby";

export default defineConfig({ plugins: [RubyPlugin(), contentMapper()] });
```

- `app/views` is outside Vite's root (`app/frontend`). Imported schema files are served anyway; `server.fs.allow` isn't needed.
- Without the dev server, as in system specs, vite_ruby rebuilds only when files it watches change. Add the schemas, or tests run an old bundle:

  ```jsonc
  // config/vite.json
  "all": { "watchAdditionalPaths": ["app/views/**/*.schema.*", "config/openapi_routes.json"] }
  ```

- Vitest uses the same plugin and needs nothing more.

## jsbundling-rails

**esbuild:** its command line takes no plugins, so the default `esbuild app/javascript/*.* --bundle …` script fails with `No loader is configured for ".yaml" files`. Replace it with a script:

```js
// esbuild.config.mjs
import { build, context } from "esbuild";
import contentMapper from "action-controller-open-api/esbuild";

const options = {
  entryPoints: ["app/javascript/application.ts"],
  bundle: true,
  sourcemap: true,
  format: "esm",
  outdir: "app/assets/builds",
  publicPath: "/assets",
  plugins: [contentMapper()],
};

if (process.argv.includes("--watch")) await (await context(options)).watch();
else await build(options);
```

```json
"scripts": { "build": "node esbuild.config.mjs" }
```

`Procfile.dev`'s `yarn build --watch` keeps working. Restart it after rewriting the routes file, which esbuild doesn't watch.

**webpack:** `{ test: /\.schema\.(ya?ml|jsonc)$/, use: "action-controller-open-api/webpack" }`.

## importmap-rails

Not supported: with no build step, nothing turns a `.schema.yaml` into JavaScript for the browser. Use the gem's validation alone, or add a bundler.

## Docker and CI

A multi-stage build often copies only `package.json` and `app/frontend` into the Node stage. It now also needs:

```dockerfile
COPY vendor/npm ./vendor/npm
COPY package.json package-lock.json ./
RUN npm ci
COPY tsconfig.json vite.config.ts ./
COPY config/vite.json config/openapi_routes.json ./config/
COPY app/frontend ./app/frontend
COPY app/views ./app/views
```

- `vendor/npm` must come before `npm ci`, and neither it nor the schema files may be in `.dockerignore`.
- If the build can't find the routes file, a call to `fromOperation(usersShow)` still builds, and throws a `TypeError` in the browser. `tsc` in the same place catches it.
- CI jobs that run only on frontend changes must also run for `app/views/**/*.schema.*` and `config/openapi_routes.json`.
