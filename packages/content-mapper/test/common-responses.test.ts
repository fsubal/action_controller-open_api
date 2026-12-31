// `_responses.schema.yaml`: which operations get its responses, as the gem has them, and how tsc and
// the bundlers learn that it changed.
import assert from "node:assert/strict";
import { spawn, spawnSync } from "node:child_process";
import { mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { test, type TestContext } from "node:test";
import { fileURLToPath, pathToFileURL } from "node:url";
import type { Result } from "../src/kit/define.ts";
import { javascript } from "../src/kit/run.ts";
import mapper from "../src/mapper.ts";
import vite from "../src/vite.ts";

const modules = fileURLToPath(new URL("../example/node_modules", import.meta.url));
const views = "app/views";
const show = `${views}/api/users/show.schema.yaml`;
const common = `${views}/api/_responses.schema.yaml`;
const json = (schema: string) => `{ content: { application/json: { schema: ${schema} } } }`;

function project(t: TestContext, files: Record<string, string> = {}) {
  const root = realpathSync(mkdtempSync(join(tmpdir(), "content-mapper-common-")));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const write = (name: string, text: string) => {
    mkdirSync(dirname(join(root, name)), { recursive: true });
    writeFileSync(join(root, name), text);
  };
  for (const [name, text] of Object.entries(files)) write(name, text);
  const transform = (name: string, source: string) => mapper.transform(source, join(root, name)) as Result;
  return { root, write, transform };
}

type Applied = { name: string; files: Record<string, string>; responses: object; statuses: string[] };
type Fixtures = { applied: Applied[]; rejected: { name: string; content: unknown }[]; rejected_schemas: { name: string; schema: object }[] };
const fixtures = JSON.parse(readFileSync(new URL("../../../spec/fixtures/common_responses/cases.json", import.meta.url), "utf8")) as Fixtures;

const statusesIn = (code: string) => Object.keys((JSON.parse(/^const operation = (.*) as const;$/m.exec(code)![1]!) as { responses: object }).responses).sort();

for (const { name, files, responses, statuses } of fixtures.applied) {
  test(`common responses are added ${name}, as in the gem`, (t) => {
    const { transform } = project(t, Object.fromEntries(Object.entries(files).map(([file, text]) => [`${views}/${file}`, text])));
    const { code, diagnostics } = transform(show, JSON.stringify({ responses }));
    assert.deepEqual(diagnostics, []);
    assert.deepEqual(statusesIn(code), [...statuses].sort());
  });
}

test("the common responses that the gem rejects", (t) => {
  const { write, transform } = project(t);
  for (const { name, content } of fixtures.rejected) {
    write(common, JSON.stringify(content));
    assert.equal(transform(common, JSON.stringify(content)).diagnostics!.length, 1, name);
    // A bundler sees the operation alone, so that has the problem too.
    assert.match(transform(show, "responses: {}").diagnostics![0]!.message, /_responses\.schema\.yaml: /, name);
  }
  for (const { name, schema } of fixtures.rejected_schemas) {
    assert.ok(transform(common, `401: ${json(JSON.stringify(schema))}`).diagnostics!.length > 0, name);
  }
  write(common, "401: *x\n");
  assert.match(transform(show, "responses: {}").diagnostics![0]!.message, /YAML/);
});

test("an operation takes the types from the module of the common responses", (t) => {
  const { write, transform } = project(t);
  const source = `400: ${json('{ $ref: "./_error.schema.yaml" }')}\n403:\n4XX: { content: { text/html: {} } }\n`;
  write(common, source);
  const operation = transform(show, "responses: { 200: {}, 400: {} }").code;
  assert.match(operation, /^import type \{ Responses as Common \} from "\.\.\/_responses\.schema\.yaml";$/m);
  assert.match(operation, /^export type Responses = \{\n {2}200: undefined;\n {2}400: undefined;\n {2}403: Common\[403\];\n {2}"4XX": Common\["4XX"\];\n\};$/m);
  assert.match(operation, /"responses":\{"200":"none","400":"none","403":"none","4XX":"blob"\}/);
  assert.doesNotMatch(javascript(operation), /import|Common/);

  const module = transform(common, source);
  assert.deepEqual(module.diagnostics, []);
  assert.match(module.code, /^import type \{ Schema as Partial0 \} from "\.\/_error\.schema\.yaml";\nexport type Responses = \{\n {2}400: Partial0;\n {2}403: undefined;\n {2}"4XX": Blob;\n\};$/m);
});

test("an operation without responses gets none, as in the gem", (t) => {
  const { transform } = project(t, { [common]: "401: {}\n" });
  assert.doesNotMatch(transform(show, "summary: Begun").code, /401/);
});

test("common responses in .schema.json are a problem, and no partial", (t) => {
  const { transform } = project(t, { [`${views}/_responses.schema.json`]: "{}" });
  assert.match(transform(show, "responses: {}").diagnostics![0]!.message, /Rename it to \.schema\.jsonc/);
  const other = project(t);
  assert.match(other.transform(show, `responses: { 200: ${json('{ $ref: "../_responses.schema.yaml" }')} }`).diagnostics![0]!.message, /holds common responses, not a schema/);
});

test("their examples are typed, in the module of the common responses", (t) => {
  const { transform } = project(t);
  const { code } = transform(common, `401: { content: { application/json: { schema: { type: string }, example: a } } }`);
  assert.match(code, /export const examples: \{ body: \{ {2}\}; responses: \{ "401": \{ "default": string \} \} \}/);
});

/** A project whose main.ts needs `error` of the 401 to be a number. */
const typed = {
  [show]: "responses: { 200: {} }\n",
  "package.json": '{ "type": "module" }',
  "main.ts": `import type { Responses } from "./${show}";\ndeclare const responses: Responses;\nexport const error: number = responses[401].error;\n`,
};
const withError = (type: string) => `401: ${json(`{ type: object, required: [error], properties: { error: { type: ${type} } } }`)}\n`;
const tsconfig = (options: object, files = ["main.ts"]) =>
  JSON.stringify({ compilerOptions: { module: "esnext", moduleResolution: "bundler", target: "es2023", strict: true, noEmit: true, types: [], ...options }, contentMappers: [{ package: "action-controller-open-api" }], files });

test("tsc --watch notices common responses that appear, change and go", { timeout: 60_000 }, async (t) => {
  const { root, write } = project(t, { ...typed, "tsconfig.json": tsconfig({}) });
  symlinkSync(modules, join(root, "node_modules"));
  const tsc = spawn("node", ["node_modules/typescript/bin/tsc", "--runExternalCode", "--watch"], { cwd: root });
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

  await reports(/Property '401' does not exist[\s\S]*Found 1 error/);
  write(common, withError("integer"));
  await reports(/Found 0 errors/);
  write(common, withError("string"));
  await reports(/'string' is not assignable[\s\S]*Found 1 error/);
  // A nearer file takes over.
  write(`${views}/api/users/_responses.schema.yaml`, withError("integer"));
  await reports(/Found 0 errors/);
  rmSync(join(root, `${views}/api/users/_responses.schema.yaml`));
  await reports(/'string' is not assignable[\s\S]*Found 1 error/);
  rmSync(join(root, common));
  await reports(/Property '401' does not exist[\s\S]*Found 1 error/);
});

for (const [name, directory] of Object.entries({ "above the views": ".", "beside the application": "web" })) {
  test(`an incremental tsc notices changed common responses, from ${name}`, { timeout: 60_000 }, (t) => {
    const main = typed["main.ts"].replace("./app", directory === "." ? "./app" : "../api/app");
    const at = directory === "." ? "" : "api/";
    const { root, write } = project(t, { [`${at}${show}`]: typed[show]!, "package.json": typed["package.json"], [`${directory}/main.ts`]: main, [`${directory}/tsconfig.json`]: tsconfig({ incremental: true }) });
    symlinkSync(modules, join(root, "node_modules"));
    const tsc = () => {
      const { stdout, stderr } = spawnSync("node", [join(root, "node_modules/typescript/bin/tsc"), "--runExternalCode"], { cwd: join(root, directory), encoding: "utf8" });
      return `${stdout}${stderr}`;
    };
    assert.match(tsc(), /Property '401' does not exist/);
    write(`${at}${common}`, withError("integer"));
    assert.equal(tsc(), "");
    write(`${at}${common}`, withError("string"));
    assert.match(tsc(), /'string' is not assignable/);
    rmSync(join(root, `${at}${common}`));
    assert.match(tsc(), /Property '401' does not exist/);
  });
}

type ViteServer = { transformRequest(url: string): Promise<{ code: string } | null>; close(): Promise<void> };

// Vite watches by other means on macOS than elsewhere, which can be had there too.
for (const [name, watch] of Object.entries({ "as it does here": {}, "as it does on Linux": { useFsEvents: false, usePolling: false } })) {
  test(`Vite's dev server follows the common responses from outside its root, watching ${name}`, { timeout: 30_000 }, async (t) => {
    const { root, write } = project(t, { [show]: "responses: { 200: {} }\n", "app/frontend/main.js": "" });
    const { createServer } = (await import(pathToFileURL(join(modules, "vite/dist/node/index.js")).href)) as { createServer(config: object): Promise<ViteServer> };
    const server = await createServer({ configFile: false, root: join(root, "app/frontend"), logLevel: "silent", server: { middlewareMode: true, ws: false, watch }, plugins: [vite()] });
    t.after(() => server.close());
    const becomes = async (expected: string) => {
      for (let tries = 0; ; tries++) {
        const { code } = (await server.transformRequest(`/@fs${join(root, show)}`))!;
        const found = /"responses":\{([^}]*)\}/.exec(code)?.[1];
        if (found === expected) return;
        assert.ok(tries < 100, `still ${found}, not ${expected}`);
        await new Promise((resolve) => setTimeout(resolve, 100));
      }
    };
    await becomes('"200":"none"');
    // The watcher takes a moment to begin, and reports nothing written before that.
    await new Promise((resolve) => setTimeout(resolve, 1000));
    write(common, "401: {}\n");
    await becomes('"200":"none","401":"none"');
    write(common, withError("string"));
    await becomes('"200":"none","401":"json"');
    rmSync(join(root, common));
    await becomes('"200":"none"');
  });
}

/** What a build prints without common responses, once there are some, and once they have changed. */
function across(t: TestContext, files: Record<string, string>, ...args: string[]) {
  const { root, write } = project(t, { [show]: "responses: { 200: {} }\n", "package.json": '{ "type": "module" }', ...files });
  // Its own directory, for the caches the tools keep in node_modules.
  mkdirSync(join(root, "node_modules"));
  for (const name of ["action-controller-open-api", "vitest", "vite", "webpack"]) symlinkSync(realpathSync(join(modules, name)), join(root, "node_modules", name));
  const run = () => {
    const { stdout, stderr } = spawnSync("node", args, { cwd: root, encoding: "utf8" });
    return /KIND=(\S+)/.exec(stdout)?.[1] ?? `${stdout}${stderr}`;
  };
  const seen = [run()];
  for (const text of ["401: {}\n", withError("string")]) {
    write(common, text);
    seen.push(run());
  }
  return seen;
}

test("Vitest's module cache follows the common responses", (t) => {
  const seen = across(t, {
    "a.test.ts": `import { writeSync } from "node:fs";\nimport { test } from "vitest";\nimport show from "./${show}";\ntest("a", () => void writeSync(1, "KIND=" + show.responses[401] + "\\n"));\n`,
    "vite.config.js": `import contentMapper from "action-controller-open-api/vite";\nexport default { plugins: [contentMapper()], test: { pool: "forks" } };\n`,
  }, "node_modules/vitest/vitest.mjs", "run");
  assert.deepEqual(seen, ["undefined", "none", "json"]);
});

test("webpack's cache on disk follows the common responses", (t) => {
  const seen = across(t, {
    "main.js": `import show from "./${show}";\nconsole.log("KIND=" + show.responses[401]);\n`,
    "build.js": `import webpack from "webpack";
const compiler = webpack({ mode: "development", target: "node", entry: "./main.js", output: { path: import.meta.dirname + "/dist", filename: "main.cjs" }, cache: { type: "filesystem", cacheDirectory: import.meta.dirname + "/cache" }, module: { rules: [{ test: /\\.schema\\.yaml$/, use: "action-controller-open-api/webpack" }] } });
compiler.run((error, stats) => (error || stats.hasErrors() ? console.log(error ?? stats.toString()) : compiler.close(() => import("./dist/main.cjs"))));\n`,
  }, "build.js");
  assert.deepEqual(seen, ["undefined", "none", "json"]);
});
