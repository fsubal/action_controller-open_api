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
- The client sends `Accept: application/json` where the schema has a JSON response, so one action can serve both with `respond_to`. The schema describes the JSON only.
- **Where actions serve HTML too, validate JSON requests only.** The gem parses every response whose status has an `application/json` schema, so an HTML page raises `ResponseValidationError`. Add the format to the condition in SKILL.md:

  ```ruby
  around_action :validate_by_openapi_schema!, if: -> { Rails.env.local? && request.format.json? }
  ```

- If a `before_action` redirects to a sign-in page, `fetch` follows it and gets HTML with status 200, and parsing the JSON fails. Answer JSON requests with a 401, and declare it.
- If the app is mounted under a prefix (`relative_url_root`), the routes file doesn't have it: pass it as `baseUrl`.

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
