// What schema files become. How the types behave in a client is checked by example/src/types.ts.
import assert from "node:assert/strict";
import { readdirSync, readFileSync } from "node:fs";
import { test } from "node:test";
import mapper from "../src/mapper.ts";
import { javascript } from "../src/kit/run.ts";
import { parse } from "../src/parse.ts";
import type { Result } from "../src/kit/define.ts";

const yaml = (source: string) => mapper.transform(source, "/app/show.schema.yaml") as Result;

/** The type a schema becomes, given as JSON, which is YAML too. */
function typeOf(schema: unknown, defs: object = {}, contentType = "application/json"): string {
  const { code, diagnostics } = yaml(JSON.stringify({ $defs: defs, requestBody: { content: { [contentType]: { schema } } } }));
  assert.deepEqual(diagnostics, []);
  return /^export type Body = (.*);$/m.exec(code)![1]!;
}

/** The text each diagnostic points at, and its message. */
const problems = (source: string, path = "/app/show.schema.yaml") =>
  (mapper.transform(source, path) as Result).diagnostics!.map((d) => [source.slice(d.start, d.start + d.length), d.message]);

const fixtures = new URL("../../../spec/fixtures/schema_files/", import.meta.url);
for (const name of readdirSync(fixtures).filter((name) => name.includes(".schema."))) {
  test(`reads ${name} as the gem does`, () => {
    const expected = readFileSync(new URL(name.replace(/\.schema\..*/, ".expected.json"), fixtures), "utf8");
    const file = parse(readFileSync(new URL(name, fixtures), "utf8"), name);
    assert.deepEqual(file.diagnostics, []);
    // Through JSON, since jsonc-parser's objects have no prototype.
    assert.deepEqual(JSON.parse(JSON.stringify(file.value)), JSON.parse(expected));
  });
}

test("scalars, null, enum and const", () => {
  assert.equal(typeOf({ type: "integer" }), "number");
  assert.equal(typeOf({ type: ["integer", "number"] }), "number");
  assert.equal(typeOf({ type: ["string", "null"] }), "(string | null)");
  // OpenAPI 3.0's `nullable` is no keyword of 3.1, and the gem rejects null there.
  assert.equal(typeOf({ type: "string", nullable: true }), "string");
  assert.equal(typeOf({ type: "string", enum: ["a", "b"] }), '("a" | "b")');
  assert.equal(typeOf({ const: 1 }), "1");
  assert.equal(typeOf({}), "unknown");
  assert.equal(typeOf({ type: "string", minLength: 1 }), "string");
});

test("objects and arrays", () => {
  assert.equal(typeOf({ type: "object", required: ["a"], properties: { a: { type: "string" }, "b-c": { type: "boolean" } } }), '{ a: string; "b-c"?: boolean }');
  assert.equal(typeOf({ properties: { a: { type: "string" } } }), "{ a?: string }");
  assert.equal(typeOf({ type: "object" }), "{ [key: string]: unknown }");
  assert.equal(typeOf({ type: "object", additionalProperties: { type: "integer" } }), "{ [key: string]: number }");
  assert.equal(typeOf({ type: "object", required: ["a"], properties: { a: { type: "string" } }, additionalProperties: true }), "{ a: string; [key: string]: unknown }");
  assert.equal(typeOf({ type: "array", items: { type: ["string", "null"] } }), "((string | null))[]");
  assert.equal(typeOf({ type: "array" }), "unknown[]");
});

test("compositions", () => {
  const a = { type: "object", required: ["a"], properties: { a: { type: "string" } } };
  assert.equal(typeOf({ oneOf: [a, { type: "null" }] }), "({ a: string } | null)");
  assert.equal(typeOf({ type: "object", allOf: [a, { required: ["b"], properties: { b: {} } }] }), "({ a: string } & { b: unknown })");
  assert.equal(typeOf({ $ref: "#/$defs/A" }, { A: a }), 'Schemas["A"]');
});

test("a $ref is read as a URI and a JSON Pointer", () => {
  const defs = { "My Item": {}, 利用者: {}, "a/b~c": {}, "100%": {} };
  for (const [ref, name] of [["My%20Item", "My Item"], ["%E5%88%A9%E7%94%A8%E8%80%85", "利用者"], ["a~1b~0c", "a/b~c"], ["100%", "100%"]]) {
    assert.equal(typeOf({ $ref: `#/$defs/${ref}` }, defs), `Schemas[${JSON.stringify(name)}]`);
  }
  assert.equal(typeOf({ $ref: "#/%24defs/My%20Item" }, defs), 'Schemas["My Item"]');
});

test("a schema's own $defs shadow the operation's", () => {
  assert.equal(typeOf({ $defs: { A: { type: "string" } }, $ref: "#/$defs/A" }, { A: { type: "integer" } }), 'Schemas["A2"]');
});

test("a binary string is a file in a multipart form alone", () => {
  const schema = { type: "object", properties: { file: { type: "string", format: "binary" } } };
  assert.equal(typeOf(schema, {}, "multipart/form-data"), "{ file?: Blob }");
  assert.equal(typeOf(schema), "{ file?: string }");
});

test("a form's files are kept through $ref, apart from the definition's use elsewhere", () => {
  const { code, diagnostics } = yaml(`
requestBody: { content: { multipart/form-data: { schema: { $ref: "#/$defs/Upload" } } } }
responses:
  200: { content: { application/json: { schema: { $ref: "#/$defs/Upload" } } } }
$defs:
  File: { type: string, format: binary }
  Name: { type: string }
  Upload:
    type: object
    properties: { file: { $ref: "#/$defs/File" }, name: { $ref: "#/$defs/Name" }, next: { $ref: "#/$defs/Upload" } }
`);
  assert.deepEqual(diagnostics, []);
  assert.match(code, /  File: string;\n/);
  assert.match(code, /  FileForm: Blob;\n/);
  assert.match(code, /  Upload: \{ file\?: Schemas\["File"\]; name\?: Schemas\["Name"\]; next\?: Schemas\["Upload"\] \};/);
  assert.match(code, /  UploadForm: \{ file\?: Schemas\["FileForm"\]; name\?: Schemas\["Name"\]; next\?: Schemas\["UploadForm"\] \};/);
  assert.match(code, /Body = Schemas\["UploadForm"\];/);
  assert.match(code, /  200: Schemas\["Upload"\];/);
  assert.doesNotMatch(code, /NameForm/);
});

test("a status with JSON and other content has the types of both", () => {
  const { code } = yaml(`responses:\n  200: { content: { application/json: { schema: { type: integer } }, text/csv: {} } }`);
  assert.match(code, /  200: \(number \| Blob\);/);
  assert.match(code, /"200":"negotiated"/);
});

test("responses: JSON, other content, none, and statuses", () => {
  const { code } = yaml(`
responses:
  200: { content: { application/json: { schema: { type: string } } } }
  201: { content: { text/csv: {} } }
  204: { description: none }
  422: { content: { application/problem+json: { schema: { type: integer } } } }
  4XX: {}
  default: {}
  x-note: {}
`);
  assert.match(code, /Responses = \{\n  200: string;\n  201: Blob;\n  204: undefined;\n  422: number;\n  "4XX": undefined;\n  "default": undefined;\n\}/);
  assert.match(code, /"responses":\{"200":"json","201":"blob","204":"none","422":"json","4XX":"none","default":"none"\}/);
});

const refs = JSON.parse(readFileSync(new URL("../../../spec/fixtures/partial_schemas/refs.json", import.meta.url), "utf8")) as { accepted: string[]; rejected: string[] };
const bodyWith = (ref: string, contentType = "application/json") => `requestBody: { content: { ${contentType}: { schema: { $ref: ${JSON.stringify(ref)} } } } }`;

test("the references to partials that the gem accepts and rejects", () => {
  for (const ref of refs.accepted) {
    const { code, diagnostics } = mapper.transform(bodyWith(ref), "/srv/app/views/users/show.schema.yaml") as Result;
    assert.deepEqual(diagnostics, [], ref);
    assert.match(code, /^import type \{ Schema as Partial0 \} from "\.\.?\/.*";\n[^]*^export type Body = Partial0;$/m, ref);
  }
  for (const ref of refs.rejected) assert.match(problems(bodyWith(ref), "/srv/app/views/users/show.schema.yaml")[0]?.[1] ?? "", /^Unsupported \$ref/, ref);
  // Outside of app/views, what the view path is can't be known.
  assert.deepEqual(problems(bodyWith("../../_user.schema.yaml"), "/srv/api/users/show.schema.yaml"), []);
  // A partial is held to the same, and in an engine its own app/views counts.
  const inEngine = (ref: string) => problems(`$ref: ${ref}`, "/srv/app/views/engine/app/views/users/_a.schema.yaml");
  assert.deepEqual(inEngine("../_b.schema.yaml"), []);
  assert.match(inEngine("../../_b.schema.yaml")[0]![1]!, /in the same app\/views/);
  assert.match(yaml(bodyWith("../shared/_my%20error.schema.yml")).code, /from "\.\.\/shared\/_my error\.schema\.yml"/);
  assert.match(problems(bodyWith("./_user.schema.json"))[0]![1]!, /Rename it to \.schema\.jsonc/);
});

test("a partial is imported once, by one path, and leaves nothing in the JavaScript", () => {
  const { code } = yaml(`
requestBody: { content: { multipart/form-data: { schema: { $ref: "#/$defs/Form" } } } }
responses:
  200: { content: { application/json: { schema: { anyOf: [{ $ref: "_user.schema.yaml" }, { $ref: "./_user.schema.yaml" }, { $ref: "../a/_b.schema.yml" }] } } } }
$defs:
  Form: { type: object, properties: { user: { $ref: "../app/../app/_user.schema.yaml" } } }
`);
  assert.equal(code.match(/^import/gm)!.length, 3);
  assert.match(code, /  200: \(Partial1 \| Partial2\);/);
  assert.match(code, /  FormForm: \{ user\?: Partial0Form \};/);
  assert.doesNotMatch(javascript(code), /import|Partial/);
});

test("the partials that the gem accepts and rejects", () => {
  const contents = JSON.parse(readFileSync(new URL("../../../spec/fixtures/partial_schemas/contents.json", import.meta.url), "utf8")) as { accepted: unknown[]; rejected: unknown[] };
  const found = (content: unknown) => problems(JSON.stringify(content), "/srv/app/views/users/_a.schema.jsonc");
  for (const content of contents.accepted) assert.deepEqual(found(content), [], JSON.stringify(content));
  for (const content of contents.rejected) assert.equal(found(content).length, 1, JSON.stringify(content));
  assert.deepEqual(found(contents.rejected[0]), [['"urn:example:user"', "A partial can have no $id. It is referred to by its path."]]);
});

test("a partial is a module of types", () => {
  const partial = (source: string) => mapper.transform(source, "/app/_user.schema.yaml") as Result;
  const plain = partial(`type: object\nproperties: { role: { $ref: "#/$defs/Role" } }\n$defs: { Role: { enum: [a] } }`);
  assert.deepEqual(plain.diagnostics, []);
  assert.equal(plain.code, `export type Schemas = {\n  Role: "a";\n};\nexport type Schema = { role?: Schemas["Role"] };\nexport type SchemaForm = Schema;\n`);
  assert.equal(javascript(plain.code).trim(), "");
  assert.match(partial("{ type: string, format: binary }").code, /Schema = string;\nexport type SchemaForm = Blob;/);
  assert.match(partial("true").code, /Schema = unknown;/);
  assert.deepEqual(partial(`$ref: "#/$defs/None"`).diagnostics!.map((d) => d.message), ['"None" is not defined in $defs.']);
  assert.match(partial("responses: {}").diagnostics![0]!.message, /leading underscore is a partial/);
  assert.match(partial("").diagnostics![0]!.message, /Expected a schema/);
});

test("problems are reported where they are", () => {
  assert.deepEqual(problems(`responses:\n  200: { content: { application/json: { schema: { $ref: "./user.yaml" } } } }`), [
    [`"./user.yaml"`, `Unsupported $ref "./user.yaml". action_controller-open_api resolves only "#/$defs/<name>" and partials, as in "./_user.schema.yaml".`],
  ]);
  assert.deepEqual(problems(`responses:\n  404: { $ref: "#/components/responses/NotFound" }`), [[`"#/components/responses/NotFound"`, "action_controller-open_api resolves $ref only inside a schema."]]);
  assert.deepEqual(problems("a: &x { b: 1 }\nc: *x\n"), [["*x", "YAML aliases are not supported by action_controller-open_api. Use $defs and $ref."]]);
  assert.deepEqual(problems("example: 2024-01-01\n"), [["2024-01-01", "An unquoted date is not supported by action_controller-open_api. Quote it."]]);
  assert.match(problems(`{ "a": }`, "/app/a.schema.jsonc")[0]![1]!, /^Invalid JSONC: ValueExpected/);
  assert.match(problems("")[0]![1]!, /Expected an OpenAPI operation object/);
});
