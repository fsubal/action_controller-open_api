// The routes file: how a schema file finds its route, and how tsc learns that the routes changed.
import assert from "node:assert/strict";
import { spawn, spawnSync } from "node:child_process";
import { mkdirSync, mkdtempSync, realpathSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { test, type TestContext } from "node:test";
import { fileURLToPath, pathToFileURL } from "node:url";
import type { Result } from "../src/kit/define.ts";
import mapper from "../src/mapper.ts";
import { routesOf } from "../src/routes.ts";
import vite from "../src/vite.ts";

const show = "app/views/users/show.schema.yaml";
const routes = (...paths: string[]) => JSON.stringify({ version: 1, routes: { [show]: paths.map((path) => ({ path, method: "GET" })) } });

const modules = fileURLToPath(new URL("../example/node_modules", import.meta.url));

type ViteServer = { transformRequest(url: string): Promise<{ code: string } | null>; close(): Promise<void> };

function project(t: TestContext, files: Record<string, string>) {
  const directory = realpathSync(mkdtempSync(join(tmpdir(), "content-mapper-routes-")));
  t.after(() => rmSync(directory, { recursive: true, force: true }));
  // tsc watches no `config` as near the filesystem's root as /tmp/x/config.
  const root = join(directory, "srv/app");
  const write = (name: string, text: string) => {
    mkdirSync(dirname(join(root, name)), { recursive: true });
    writeFileSync(join(root, name), text);
  };
  for (const [name, text] of Object.entries(files)) write(name, text);
  return { root, write };
}

test("a route is found by the schema file's path from the nearest routes file", (t) => {
  const { root, write } = project(t, { "config/openapi_routes.json": routes("/users/{id}") });
  assert.deepEqual(routesOf(join(root, show)), [{ path: "/users/{id}", method: "GET" }]);
  assert.deepEqual(routesOf(join(root, "app/views/users/index.schema.yaml")), []);
  // An application inside another one's directory has its own.
  write("apps/admin/config/openapi_routes.json", routes("/admin/users/{id}"));
  assert.equal(routesOf(join(root, "apps/admin", show))[0]?.path, "/admin/users/{id}");
});

test("the module has the route where there is one, and is the same as before where there is not", (t) => {
  const { root, write } = project(t, {});
  const code = () => (mapper.transform("responses: {}", join(root, show)) as Result).code;
  assert.doesNotMatch(code(), /route/);
  write("config/openapi_routes.json", routes("/users/{id}"));
  assert.match(code(), /^const operation = \{"route":\{"path":"\/users\/\{id\}","method":"GET"\},/m);
});

test("the routes are read in order, and keys not known are ignored", (t) => {
  const { root, write } = project(t, { "config/openapi_routes.json": routes("/users/{id}", "/teams/{team_id}/users/{id}") });
  assert.deepEqual(routesOf(join(root, show)).map(({ path }) => path), ["/users/{id}", "/teams/{team_id}/users/{id}"]);
  write("config/openapi_routes.json", JSON.stringify({ version: 1, later: true, routes: { [show]: [{ path: "/a", method: "GET", name: "a" }] } }));
  assert.deepEqual(routesOf(join(root, show)), [{ path: "/a", method: "GET" }]);
  write("config/openapi_routes.json", routes());
  assert.deepEqual(routesOf(join(root, show)), []);
});

test("of several routes, the one with the schema's path parameters is taken", (t) => {
  const { root, write } = project(t, {});
  const chosen = (parameters: string[], ...paths: string[]) => {
    write("config/openapi_routes.json", routes(...paths));
    const source = JSON.stringify({ parameters: parameters.map((name) => ({ name, in: "path", required: true })), responses: {} });
    const { route, candidates } = JSON.parse(/^const operation = (.*) as const;$/m.exec((mapper.transform(source, join(root, show)) as Result).code)![1]!);
    return candidates ?? route?.path;
  };
  const nested = ["/users/{user_id}/items", "/items"];
  assert.equal(chosen([], ...nested), "/items");
  assert.equal(chosen(["user_id"], ...nested), "/users/{user_id}/items");
  // In whatever order the schema has them.
  assert.equal(chosen(["id", "user_id"], "/items/{id}", "/users/{user_id}/items/{id}"), "/users/{user_id}/items/{id}");
  // None fits: the first, for the client's types to say what is wrong.
  assert.equal(chosen(["id"], ...nested), "/users/{user_id}/items");
  assert.deepEqual(chosen([], "/items", "/users/{user_id}/items", "/v2/items"), ["GET /items", "GET /v2/items"]);
});

test("tsc asks for the path and method where several routes fit, and names them", (t) => {
  const { root, write } = project(t, {
    "config/openapi_routes.json": routes("/users", "/v2/users"),
    [show]: "responses: { '200': {} }\n",
    "package.json": '{ "type": "module" }',
    "tsconfig.json": JSON.stringify({ compilerOptions: { module: "esnext", moduleResolution: "bundler", target: "es2023", strict: true, noEmit: true, types: [] }, contentMappers: [{ package: "action-controller-open-api" }], files: ["main.ts"] }),
  });
  symlinkSync(modules, join(root, "node_modules"));
  const tsc = (args: string) => {
    write("main.ts", `import { createClient } from "action-controller-open-api/client";\nimport show from "./${show}";\ncreateClient().fromOperation(${args});\n`);
    return spawnSync("node", ["node_modules/typescript/bin/tsc", "--runExternalCode"], { cwd: root, encoding: "utf8" }).stdout;
  };
  assert.match(tsc("show"), /'readonly \["GET \/users", "GET \/v2\/users"\]' is not assignable to type '"Several routes fit the schema: pass the path and method of one"'/);
  assert.equal(tsc('"/v2/users", "GET", show'), "");
});

test("a routes file of another version is a problem that says what to update", (t) => {
  const { root } = project(t, { "config/openapi_routes.json": JSON.stringify({ version: 2, routes: {} }) });
  const { diagnostics } = mapper.transform("responses: {}", join(root, show)) as Result;
  assert.match(diagnostics![0]!.message, /has version 2, .* reads version 1\. Update/);
});

test("a routes file that cannot be read is a problem, not a missing route", (t) => {
  const { root, write } = project(t, {});
  const route = { path: "/", method: "GET" };
  // The last is the format before there were versions.
  for (const text of ["<<<<<<< HEAD", "[]", '{ "version": 1 }', JSON.stringify({ version: 1, routes: { [show]: route } }), JSON.stringify({ version: 1, routes: { [show]: [{ ...route, method: "get" }] } }), JSON.stringify({ [show]: route })]) {
    write("config/openapi_routes.json", text);
    const { diagnostics } = mapper.transform("responses: {}", join(root, show)) as Result;
    assert.match(diagnostics![0]!.message, /openapi_routes\.json is not a routes file/);
  }
});

/** What a build prints without a routes file, once there is one, and once the route has changed. */
function acrossRoutes(files: Record<string, string>, t: TestContext, run: (root: string) => string) {
  const { root, write } = project(t, { [show]: "responses: {}\n", "package.json": '{ "type": "module" }', "config/routes.rb": "", ...files });
  // Its own directory, for the caches the tools keep in node_modules.
  mkdirSync(join(root, "node_modules"));
  for (const name of ["action-controller-open-api", "vitest", "vite", "webpack"]) symlinkSync(realpathSync(join(modules, name)), join(root, "node_modules", name));
  const seen = [run(root)];
  for (const path of ["/a", "/b"]) {
    write("config/openapi_routes.json", routes(path));
    seen.push(run(root));
  }
  return seen;
}

const node = (root: string, ...args: string[]) => {
  const { stdout, stderr } = spawnSync("node", args, { cwd: root, encoding: "utf8" });
  return /ROUTE=(\S+)/.exec(stdout)?.[1] ?? `${stdout}${stderr}`;
};

test("Vitest's module cache follows the routes", (t) => {
  const seen = acrossRoutes({
    "a.test.ts": `import { writeSync } from "node:fs";\nimport { test } from "vitest";\nimport show from "./${show}";\n// Past Vitest, which may hold back what a passing test logs.\ntest("a", () => void writeSync(1, "ROUTE=" + show.route?.path + "\\n"));\n`,
    "vite.config.js": `import contentMapper from "action-controller-open-api/vite";\nexport default { plugins: [contentMapper()], test: { pool: "forks" } };\n`,
  }, t, (root) => node(root, "node_modules/vitest/vitest.mjs", "run"));
  assert.deepEqual(seen, ["undefined", "/a", "/b"]);
});

test("webpack's cache on disk follows the routes", (t) => {
  const seen = acrossRoutes({
    "main.js": `import show from "./${show}";\nconsole.log("ROUTE=" + show.route?.path);\n`,
    "build.js": `import webpack from "webpack";
const compiler = webpack({ mode: "development", target: "node", entry: "./main.js", output: { path: import.meta.dirname + "/dist", filename: "main.cjs" }, cache: { type: "filesystem", cacheDirectory: import.meta.dirname + "/cache" }, module: { rules: [{ test: /\\.schema\\.yaml$/, use: "action-controller-open-api/webpack" }] } });
compiler.run((error, stats) => (error || stats.hasErrors() ? console.log(error ?? stats.toString()) : compiler.close(() => import("./dist/main.cjs"))));\n`,
  }, t, (root) => node(root, "build.js"));
  assert.deepEqual(seen, ["undefined", "/a", "/b"]);
});

test("Vite's dev server follows the routes, from outside its root", { timeout: 30_000 }, async (t) => {
  const { root, write } = project(t, { [`apps/admin/${show}`]: "responses: {}\n", "config/routes.rb": "", "apps/admin/config/routes.rb": "", "apps/admin/app/frontend/main.js": "" });
  const { createServer } = (await import(pathToFileURL(join(modules, "vite/dist/node/index.js")).href)) as { createServer(config: object): Promise<ViteServer> };
  const server = await createServer({ configFile: false, root: join(root, "apps/admin/app/frontend"), logLevel: "silent", server: { middlewareMode: true, ws: false }, plugins: [vite()] });
  t.after(() => server.close());
  /** Asks for the module until it has the route, as a browser would after the update. */
  const becomes = async (route: string | undefined) => {
    for (let tries = 0; ; tries++) {
      const { code } = (await server.transformRequest(`/@fs${join(root, "apps/admin", show)}`))!;
      const found = /"route":\{"path":"([^"]+)"/.exec(code)?.[1];
      if (found === route) return;
      assert.ok(tries < 100, `still ${found}, not ${route}`);
      await new Promise((resolve) => setTimeout(resolve, 100));
    }
  };
  await becomes(undefined);
  // The watcher takes a moment to begin, and reports nothing written before that.
  await new Promise((resolve) => setTimeout(resolve, 1000));
  write("config/openapi_routes.json", routes("/outer").replace("app/", "apps/admin/app/"));
  await becomes("/outer");
  // A nearer file takes over from the one in use, and gives way again.
  write("apps/admin/config/openapi_routes.json", routes("/admin"));
  await becomes("/admin");
  write("apps/admin/config/openapi_routes.json", routes("/changed"));
  await becomes("/changed");
  rmSync(join(root, "apps/admin/config/openapi_routes.json"));
  await becomes("/outer");
});

test("tsc --watch reads the routes again when they appear or change", { timeout: 60_000 }, async (t) => {
  const { root, write } = project(t, {
    "config/routes.rb": "",
    [show]: "parameters: [{ name: id, in: path, required: true, schema: { type: integer } }]\nresponses: { '200': {} }\n",
    "package.json": '{ "type": "module" }',
    "main.ts": `import { createClient } from "action-controller-open-api/client";\nimport show from "./${show}";\ncreateClient().fromOperation(show);\n`,
    "tsconfig.json": JSON.stringify({ compilerOptions: { module: "esnext", moduleResolution: "bundler", target: "es2023", strict: true, noEmit: true, types: [] }, contentMappers: [{ package: "action-controller-open-api" }], files: ["main.ts"] }),
  });
  symlinkSync(modules, join(root, "node_modules"));

  const tsc = spawn("node", ["node_modules/typescript/bin/tsc", "--watch", "--runExternalCode"], { cwd: root });
  t.after(() => tsc.kill());
  let output = "";
  let wake = () => {};
  for (const stream of [tsc.stdout, tsc.stderr]) stream.on("data", (chunk: Buffer) => ((output += chunk), wake()));
  /** Waits for a check whose output matches, then forgets the output so far. */
  const reports = async (expected: RegExp) => {
    const late = setTimeout(() => (tsc.kill(), wake()), 15_000);
    while (!expected.test(output)) {
      assert.ok(!tsc.killed, `tsc never reported ${expected}:\n${output}`);
      await new Promise<void>((resolve) => (wake = resolve));
    }
    clearTimeout(late);
    output = "";
  };

  await reports(/Property 'route' is missing[\s\S]*Found 1 error/);
  write("config/openapi_routes.json", routes("/users/{id}"));
  await reports(/Found 0 errors/);
  write("config/openapi_routes.json", routes("/users/{user_id}"));
  await reports(/no path parameter[\s\S]*Found 1 error/);
});

// The routes are beside the tsconfig's directory, not above it, so only the last build says where they are.
for (const [name, compilerOptions] of Object.entries({
  "beside the tsconfig": { noEmit: true },
  "where tsBuildInfoFile says": { noEmit: true, tsBuildInfoFile: "cache/tsc.json" },
  "in outDir": { outDir: "dist" },
  "in outDir, below rootDir": { outDir: "../out", rootDir: ".." },
})) {
  test(`an incremental tsc in web/ follows the routes of api/, with its build info ${name}`, { timeout: 60_000 }, (t) => {
    const { root, write } = project(t, {
      [`api/${show}`]: "parameters: [{ name: id, in: path, required: true, schema: { type: integer } }]\nresponses: { '200': {} }\n",
      "package.json": '{ "type": "module" }',
      "web/main.ts": `import { createClient } from "action-controller-open-api/client";\nimport show from "../api/${show}";\ncreateClient().fromOperation(show);\n`,
      "web/tsconfig.json": JSON.stringify({ compilerOptions: { incremental: true, module: "esnext", moduleResolution: "bundler", target: "es2023", strict: true, types: [], ...compilerOptions }, contentMappers: [{ package: "action-controller-open-api" }], files: ["main.ts"] }),
    });
    symlinkSync(modules, join(root, "node_modules"));
    const tsc = (...args: string[]) => {
      const { status, stdout, stderr } = spawnSync("node", ["../node_modules/typescript/bin/tsc", ...args, "--runExternalCode"], { cwd: join(root, "web"), encoding: "utf8" });
      return { status, output: `${stdout}${stderr}` };
    };
    const passes = () => {
      const { status, output } = tsc();
      assert.equal(status, 0, output);
    };
    const fails = (expected: RegExp) => {
      const { status, output } = tsc();
      assert.notEqual(status, 0, "tsc kept the old routes");
      assert.match(output, expected);
    };

    fails(/Property 'route' is missing/);
    write("api/config/openapi_routes.json", routes("/users/{id}"));
    passes();
    passes();
    write("api/config/openapi_routes.json", routes("/users/{user_id}"));
    fails(/no path parameter/);
    write("api/config/openapi_routes.json", routes("/users/{id}"));
    passes();
    // Unchanged routes keep what was built.
    tsc("-b");
    assert.match(tsc("-b", "--verbose").output, /is up to date/);
  });
}
