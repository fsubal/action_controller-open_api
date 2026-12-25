// Partials under tsc: a change to one is noticed in the files that refer to it, whose own text is
// the same. What the modules look like is checked by mapper.test.ts, and the hosts by hosts.test.ts,
// since the example has a partial.
import assert from "node:assert/strict";
import { spawn, spawnSync } from "node:child_process";
import { mkdirSync, mkdtempSync, realpathSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { test, type TestContext } from "node:test";
import { fileURLToPath } from "node:url";

const modules = fileURLToPath(new URL("../example/node_modules", import.meta.url));
const user = "app/views/users/_user.schema.yaml";
const post = "app/views/posts/_post.schema.yaml";
const withId = (type: string) => `type: object\nrequired: [id]\nproperties: { id: { type: ${type} }, posts: { type: array, items: { $ref: "../posts/_post.schema.yaml" } } }\n`;

function project(t: TestContext, compilerOptions: object = {}) {
  const root = realpathSync(mkdtempSync(join(tmpdir(), "content-mapper-partials-")));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const write = (name: string, text: string) => {
    mkdirSync(dirname(join(root, name)), { recursive: true });
    writeFileSync(join(root, name), text);
  };
  write(user, withId("integer"));
  // The two refer to each other.
  write(post, `type: object\nrequired: [author]\nproperties: { author: { $ref: "../users/_user.schema.yaml" } }\n`);
  write("app/views/users/show.schema.yaml", `responses: { 200: { content: { application/json: { schema: { $ref: "./_user.schema.yaml" } } } } }\n`);
  write("package.json", '{ "type": "module" }');
  write("main.ts", `import type { Responses } from "./app/views/users/show.schema.yaml";\ndeclare const user: Responses[200];\nexport const id: number = user.posts![0]!.author.id;\n`);
  const options = { module: "esnext", moduleResolution: "bundler", target: "es2023", strict: true, noEmit: true, types: [], ...compilerOptions };
  write("tsconfig.json", JSON.stringify({ compilerOptions: options, contentMappers: [{ package: "action-controller-open-api" }], files: ["main.ts"] }));
  symlinkSync(modules, join(root, "node_modules"));
  return { root, write };
}

const args = ["node_modules/typescript/bin/tsc", "--runExternalCode"];

for (const [name, options] of Object.entries({ bundler: {}, nodenext: { module: "nodenext", moduleResolution: "nodenext" } })) {
  test(`an incremental tsc notices a changed partial, with ${name}`, { timeout: 60_000 }, (t) => {
    const { root, write } = project(t, { incremental: true, ...options });
    const tsc = () => {
      const { status, stdout, stderr } = spawnSync("node", args, { cwd: root, encoding: "utf8" });
      return { status, output: `${stdout}${stderr}` };
    };
    assert.deepEqual(tsc(), { status: 0, output: "" });
    write(user, withId("string"));
    assert.match(tsc().output, /main\.ts.*'string' is not assignable to type 'number'/);
    write(user, withId("integer"));
    assert.deepEqual(tsc(), { status: 0, output: "" });
    rmSync(join(root, user));
    assert.match(tsc().output, /show\.schema\.yaml.*Cannot find module '\.\/_user\.schema\.yaml'/);
  });
}

test("tsc --watch notices a partial that changes, goes and comes back", { timeout: 60_000 }, async (t) => {
  const { root, write } = project(t);
  const tsc = spawn("node", [...args, "--watch"], { cwd: root });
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

  await reports(/Found 0 errors/);
  write(user, withId("string"));
  await reports(/'string' is not assignable[\s\S]*Found 1 error/);
  rmSync(join(root, user));
  await reports(/Cannot find module '\.\/_user\.schema\.yaml'/);
  write(user, withId("integer"));
  await reports(/Found 0 errors/);
});
