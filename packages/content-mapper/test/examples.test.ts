// The examples of a schema file: what a module exports of them, and where tsc reports one that
// doesn't fit its schema. How they are used is in example/src/show.test.ts and types.ts.
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { mkdtempSync, realpathSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import type { MappedResult } from "../src/emit.ts";
import { javascript } from "../src/kit/run.ts";
import mapper from "../src/mapper.ts";

const transform = (source: string, path = "/app/show.schema.yaml") => mapper.transform(source, path) as MappedResult;

/** The value of `examples` at run time. */
async function examplesIn(source: string, path?: string): Promise<unknown> {
  const { code, diagnostics } = transform(source, path);
  assert.deepEqual(diagnostics, []);
  return (await import(`data:text/javascript,${encodeURIComponent(javascript(code))}`)).examples;
}

test("examples by name, a lone example, and a schema's own", async () => {
  const source = `
requestBody: { content: { application/json: { schema: { type: string }, example: a } } }
responses:
  200: { content: { application/json: { schema: { type: integer, examples: [9] }, examples: { one: { value: 1 }, far: { externalValue: "https://example.com" } } } } }
  201: { content: { application/json: { schema: { type: integer, examples: [1, 2] } } } }
  422: { content: { application/json: { example: null } } }
  4XX: { content: { application/json: {}, text/csv: { example: "a,b" } } }
`;
  assert.deepEqual(await examplesIn(source), { body: { default: "a" }, responses: { 200: { one: 1 }, 201: { 0: 1, 1: 2 }, 422: { default: null } } });
  assert.deepEqual(await examplesIn("responses: {}"), { body: {}, responses: {} });
});

test("of two JSON contents that name an example alike, the first one's is kept", async () => {
  const source = `responses: { 200: { content: { application/json: { example: 1 }, application/vnd.a+json: { example: 2 }, application/vnd.b+json: { examples: { b: { value: 3 } } } } } }`;
  assert.deepEqual(await examplesIn(source), { body: {}, responses: { 200: { default: 1, b: 3 } } });
});

test("__proto__ is a name like any other", async () => {
  for (const [path, media] of [["/app/a.schema.yaml", `{ examples: { __proto__: { value: { __proto__: { id: 1 }, name: a } } } }`], ["/app/a.schema.jsonc", `{ "examples": { "__proto__": { "value": { "__proto__": { "id": 1 }, "name": "a" } } } }`]] as const) {
    const examples = await examplesIn(`{ "responses": { "200": { "content": { "application/json": ${media} } } } }`, path);
    assert.equal(JSON.stringify(examples), '{"body":{},"responses":{"200":{"__proto__":{"__proto__":{"id":1},"name":"a"}}}}', path);
  }
});

test("a file in a form's example is a string", () => {
  const { code } = transform(`requestBody: { content: { multipart/form-data: { schema: { type: object, properties: { file: { type: string, format: binary } } }, example: { file: a } } } }`);
  assert.match(code, /Body = \{ file\?: Blob \};/);
  assert.match(code, /body: \{ "default": \{ file\?: string \} \}/);
});

test("a partial's examples are a list", async () => {
  assert.deepEqual(await examplesIn("{ type: integer, examples: [1, 2] }", "/app/_id.schema.yaml"), [1, 2]);
});

test("an example can't be a reference", () => {
  const { diagnostics } = transform(`responses: { 200: { content: { application/json: { examples: { a: { $ref: "#/components/examples/A" } } } } } }`);
  assert.match(diagnostics![0]!.message, /resolves \$ref only inside a schema/);
});

test("the mappings are in order, and lead from each value to where it is written", () => {
  const source = `responses: { 200: { content: { application/json: { example: { a: [1, "日本"], b: true } } } } }`;
  const { code, mappings } = transform(source);
  let end = 0;
  const pairs = mappings!.map(([start, length, originalStart, originalLength]) => {
    assert.ok(start >= end);
    end = start + length;
    return [code.slice(start, end), source.slice(originalStart, originalStart + originalLength)];
  });
  for (const pair of [["1", "1"], ['"日本"', '"日本"'], ["true", "true"], ["[", '[1, "日本"]']]) assert.ok(pairs.some((found) => found.join() === pair.join()), pair[0]);
});

test("tsc reports an example that doesn't fit, where it is written", (t) => {
  const root = realpathSync(mkdtempSync(join(tmpdir(), "content-mapper-examples-")));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const write = (name: string, text: string) => writeFileSync(join(root, name), text);
  symlinkSync(fileURLToPath(new URL("../example/node_modules", import.meta.url)), join(root, "node_modules"));
  write("package.json", '{ "type": "module" }');
  write("_user.schema.yaml", `type: object\nrequired: [id]\nproperties: { id: { type: integer } }\nexamples:\n  - { id: 1 }\n  - { id: "2" }\n`);
  write("show.schema.yaml", `responses:
  200:
    content:
      application/json:
        schema: { $ref: "./_user.schema.yaml" }
        examples:
          日本: { summary: 日本, value: { id: "1" } }
          gone: { value: { id: 1, name: a } }
          missing:
            value: {}
`);
  write("main.ts", `import "./show.schema.yaml";\nimport "./_user.schema.yaml";\n`);
  const compilerOptions = { module: "esnext", moduleResolution: "bundler", target: "es2023", strict: true, noEmit: true, types: [] };
  write("tsconfig.json", JSON.stringify({ compilerOptions, contentMappers: [{ package: "action-controller-open-api" }], files: ["main.ts"] }));
  const { stdout } = spawnSync("node", ["node_modules/typescript/bin/tsc", "--runExternalCode", "--pretty", "false"], { cwd: root, encoding: "utf8" });
  assert.deepEqual([...stdout.matchAll(/^(\S+\(\d+,\d+\)): error (TS\d+)/gm)].map(([, place, code]) => `${place} ${code}`).sort(), [
    "_user.schema.yaml(6,11) TS2322",
    "show.schema.yaml(10,20) TS2741",
    "show.schema.yaml(7,43) TS2322",
    "show.schema.yaml(8,41) TS2353",
  ], stdout);
});
