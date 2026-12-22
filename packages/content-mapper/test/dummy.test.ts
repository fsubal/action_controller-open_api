// The client against Rails itself: the gem's dummy app, and Rack's reading of the parameters it
// writes. Skipped where the gem's bundle is not installed, except in CI.
import assert from "node:assert/strict";
import { spawn, spawnSync } from "node:child_process";
import { once } from "node:events";
import { createServer, type AddressInfo } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import { searchParams } from "../src/client/params.ts";

const repository = fileURLToPath(new URL("../../../", import.meta.url));
const example = fileURLToPath(new URL("../example/", import.meta.url));
const skip = !process.env.CI && spawnSync("bundle", ["check"], { cwd: repository }).status !== 0 && "the gem's bundle is not installed";

const node = (...args: string[]) => {
  const result = spawnSync("node", args, { cwd: example, encoding: "utf8" });
  return { status: result.status, output: `${result.stdout}${result.stderr}` };
};

test("tsc types the dummy app's schemas, in a package without a type", () => {
  const result = node("node_modules/typescript/bin/tsc", "-p", "dummy/tsconfig.json", "--runExternalCode");
  assert.equal(result.status, 0, result.output);
});

test("the client calls the dummy app", { skip, timeout: 60_000 }, async () => {
  const probe = createServer().listen(0, "127.0.0.1");
  await once(probe, "listening");
  const { port } = probe.address() as AddressInfo;
  probe.close();

  const pid = join(tmpdir(), `content-mapper-dummy-${port}.pid`);
  const server = spawn("bundle", ["exec", "bin/rails", "server", "-b", "127.0.0.1", "-p", String(port), "-P", pid], { cwd: `${repository}test/dummy` });
  const exited = once(server, "exit");
  let log = "";
  try {
    await new Promise<void>((resolve, reject) => {
      const read = (chunk: Buffer) => {
        log += chunk;
        if (log.includes("Listening on")) resolve();
      };
      server.stdout.on("data", read);
      server.stderr.on("data", read);
      server.on("error", reject);
      server.on("exit", () => reject(new Error(`The dummy app stopped:\n${log}`)));
    });
    const result = node("--import", "action-controller-open-api/register", "dummy/client.ts", `http://127.0.0.1:${port}`);
    assert.equal(result.output, "ok\n", `${result.output}\n${log}`);
  } finally {
    server.kill();
    await exited;
  }
});

test("Rack reads nested parameters back as they were", { skip }, () => {
  const value = { q: "a b&c", ids: ["1", "2"], filter: { name: "あ", tags: ["x", "y"], range: { from: "1" } } };
  const script = `require "rack"; require "json"; puts JSON.generate(Rack::Utils.parse_nested_query(ARGV[0]))`;
  const result = spawnSync("bundle", ["exec", "ruby", "-e", script, searchParams(value).toString()], { cwd: repository, encoding: "utf8" });
  assert.equal(result.status, 0, result.stderr);
  assert.deepEqual(JSON.parse(result.stdout), value);
});
