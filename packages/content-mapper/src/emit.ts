// An operation as an ES module. Its types are the whole schema; its value is only what a client
// needs to build the request and read the response, so no schema ends up in a bundle.
//
// The examples are an export of their own, a plain literal, which a bundler drops where nothing
// imports it. Each has the type of its schema, so tsc reports one that no longer fits.
//
// A partial (`_user.schema.yaml`) is a module of types, and of its examples where it
// has any, and a reference to one is an `import type` of it. So tsc finds the partial, follows its
// changes, and allows two to refer to each other, while a bundler, which gets the code without its
// types, never hears of it. The module imports nothing else: an import would resolve from the views'
// directory, where the package may not be installed.
import type { BodyKind, OperationDescriptor, ParameterDescriptor, ResponseKind, Route } from "./client/types.ts";
import { byStatus, missingFrom, problemOf, type CommonResponses } from "./common-responses.ts";
import { ExamplesWriter, examplesOf, type Example, type Mapping } from "./examples.ts";
import type { Diagnostic, Result } from "./kit/define.ts";
import type { Path, SchemaFile } from "./parse.ts";
import { Converter, isObject, propertyName, union, type Json } from "./schema-to-ts.ts";

/** What the kit knows of a module, and where parts of it are in the schema file, for tsc (`server.ts`). */
export type MappedResult = Result & { mappings?: Mapping[] };

export function emit(file: SchemaFile, routes: Route[] = [], viewDepth = Infinity, common?: CommonResponses): MappedResult {
  const { diagnostics, report } = reporter(file);
  const operation = file.value;
  if (!isObject(operation)) {
    report([], "Expected an OpenAPI operation object.");
    return { code: "export {};\n", diagnostics };
  }

  const object = objects(report);
  const converter = new Converter(operation.$defs, report, viewDepth);
  const parameters: ParameterDescriptor[] = [];
  const members = { path: [] as string[], query: [] as string[], header: [] as string[] };
  (Array.isArray(operation.parameters) ? operation.parameters : []).forEach((value, index) => {
    const at = ["parameters", index];
    const { name, in: location, required, schema } = object(value, at);
    // The browser sends cookies itself.
    if (typeof name !== "string" || (location !== "path" && location !== "query" && location !== "header")) return;
    parameters.push({ name, in: location });
    members[location].push(`${propertyName(name)}${required === true || location === "path" ? "" : "?"}: ${converter.type(schema, [...at, "schema"])}`);
  });

  let bodyType: string | undefined;
  let bodyExamples: Example[] = [];
  let body: OperationDescriptor["body"] = null;
  const requestBody = object(operation.requestBody, ["requestBody"]);
  if (isObject(requestBody.content)) {
    const content = requestBody.content;
    // The gem's own order: JSON, then a multipart form.
    const contentType = ["application/json", "multipart/form-data", "application/x-www-form-urlencoded"].find((type) => type in content) ?? Object.keys(content)[0];
    if (contentType !== undefined) {
      const kind = bodyKind(contentType);
      const at = ["requestBody", "content", contentType];
      bodyType = kind === "raw" ? "string | Blob" : converter.type(object(content[contentType], at).schema, [...at, "schema"], kind === "multipart");
      body = { contentType, kind };
      // A file in an example is a string, as the file is written, so its type is not the form's.
      const written = kind === "raw" ? [] : examplesOf(object(content[contentType], at), at, object);
      if (written.length) {
        const type = kind === "multipart" ? converter.type((content[contentType] as Json).schema, [...at, "schema"]) : bodyType;
        bodyExamples = written.map((example) => ({ ...example, type }));
      }
    }
  }

  const { kinds: responses, types: responseTypes, examples: responseExamples } = convertResponses(isObject(operation.responses) ? operation.responses : { default: {} }, ["responses"], converter, object);
  // An operation without `responses` gets none of the common ones, as in the gem.
  const missing = common && isObject(operation.responses) ? missingFrom(operation.responses, common.responses) : [];
  for (const status of missing) {
    responses[status] = mediaOf(common!.responses[status]).kind;
    responseTypes.push(`${statusName(status)}: Common[${statusName(status)}]`);
  }

  const descriptor: OperationDescriptor = { ...chosen(routes, parameters), parameters, body, responses };
  const code = [
    ...converter.imports,
    ...(missing.length ? [`import type { Responses as Common } from ${JSON.stringify(common!.from)};`] : []),
    schemas(converter),
    `export type PathParams = ${block(members.path)};`,
    `export type Query = ${block(members.query)};`,
    `export type HeaderParams = ${block(members.header)};`,
    `export type Body = ${bodyType ?? "undefined"};`,
    `export type Responses = ${block(responseTypes)};`,
    `type Types = { path: PathParams; query: Query; header: HeaderParams; ${bodyType === undefined ? "" : `body${requestBody.required === true ? "" : "?"}: Body; `}responses: Responses };`,
    `const operation = ${JSON.stringify(descriptor)} as const;`,
    `export default operation as typeof operation & { readonly "~types"?: Types };`,
    "",
  ].join("\n");
  const writer = new ExamplesWriter(code, file.locate);
  writer.operation(bodyExamples, responseExamples);
  return { code: writer.code, diagnostics, mappings: writer.mappings };
}

/** A partial, which is a schema: its type, and its type in a form, where a file is a `Blob`. */
export function emitPartial(file: SchemaFile, viewDepth = Infinity): MappedResult {
  const { diagnostics, report } = reporter(file);
  const partial = file.value;
  if (isObject(partial) ? ["parameters", "requestBody", "responses"].some((key) => key in partial) : typeof partial !== "boolean") {
    report([], isObject(partial) ? "A file with a leading underscore is a partial, which holds a schema. Remove the underscore from an operation's." : "Expected a schema.");
    return { code: "export {};\n", diagnostics };
  }

  const { $defs, ...own } = isObject(partial) ? partial : {};
  const converter = new Converter($defs, report, viewDepth, true);
  const schema = isObject(partial) ? own : partial;
  const type = converter.type(schema, []);
  const form = converter.type(schema, [], true);
  const code = [...converter.imports, schemas(converter), `export type Schema = ${type};`, `export type SchemaForm = ${form === type ? "Schema" : form};`, ""].join("\n");
  const writer = new ExamplesWriter(code, file.locate);
  if (isObject(partial) && Array.isArray(partial.examples)) writer.partial(partial.examples);
  return { code: writer.code, diagnostics, mappings: writer.mappings };
}

/** Common responses, which are a module of their types, and of their examples as an operation has them. */
export function emitCommonResponses(file: SchemaFile, viewDepth = Infinity): MappedResult {
  const { diagnostics, report } = reporter(file);
  const problem = problemOf(file.value);
  if (problem !== undefined) {
    report([], problem);
    return { code: "export {};\n", diagnostics };
  }

  const responses = byStatus(file.value as Json);
  // The gem moves the schemas to each operation, so they are held to what a partial is.
  const converter = new Converter(undefined, report, viewDepth, true);
  for (const [status, response] of Object.entries(responses)) {
    for (const [type, media] of Object.entries(mediaOf(response).content)) {
      if (isObject(media) && isObject(media.schema) && "$defs" in media.schema) report([status, "content", type, "schema", "$defs"], "A schema of the common responses can have no $defs. Make each a partial, and refer to it.");
    }
  }
  const { types, examples } = convertResponses(responses, [], converter, objects(report));
  const writer = new ExamplesWriter([...converter.imports, `export type Responses = ${block(types)};`, ""].join("\n"), file.locate);
  writer.operation([], examples);
  return { code: writer.code, diagnostics, mappings: writer.mappings };
}

/** Reads an object of an operation. The gem resolves `$ref` in schemas alone, so one here is an error. */
const objects = (report: (path: Path, message: string) => void) => (value: unknown, path: Path): Json => {
  if (!isObject(value)) return {};
  if (typeof value.$ref === "string") report([...path, "$ref"], "action_controller-open_api resolves $ref only inside a schema.");
  return value;
};

/** What a response's `content` has, and how the client reads it. */
function mediaOf(response: unknown): { content: Json; json: string[]; media: string[]; kind: ResponseKind } {
  const content = isObject(response) && isObject(response.content) ? response.content : {};
  const media = Object.keys(content);
  const json = media.filter(isJson);
  return { content, json, media, kind: !media.length ? "none" : !json.length ? "blob" : json.length === media.length ? "json" : "negotiated" };
}

/** Responses by status, which are at `at` in the file. */
function convertResponses(source: Json, at: Path, converter: Converter, object: (value: unknown, path: Path) => Json) {
  const kinds: Record<string, ResponseKind> = {};
  const types: string[] = [];
  const examples: [status: string, examples: Example[]][] = [];
  for (const [status, value] of Object.entries(source)) {
    if (!/^([1-5](\d\d|XX)|default)$/.test(status)) continue;
    const { content, json, media, kind } = mediaOf(object(value, [...at, status]));
    const jsonTypes = json.map((contentType) => {
      const path = [...at, status, "content", contentType];
      return converter.type(object(content[contentType], path).schema, [...path, "schema"]);
    });
    // Of two JSON contents that name an example alike, the first one's is kept.
    const named = new Map<string, Example>();
    json.forEach((contentType, index) => {
      const path = [...at, status, "content", contentType];
      for (const example of examplesOf(object(content[contentType], path), path, object)) {
        if (!named.has(example.name)) named.set(example.name, { ...example, type: jsonTypes[index]! });
      }
    });
    if (named.size) examples.push([status, [...named.values()]]);
    const all = json.length < media.length ? [...jsonTypes, "Blob"] : jsonTypes;
    kinds[status] = kind;
    types.push(`${statusName(status)}: ${all.length ? union(all) : "undefined"}`);
  }
  return { kinds, types, examples };
}

const statusName = (status: string): string => (/^\d+$/.test(status) ? status : JSON.stringify(status));

/** Collects problems, each once: a definition with a file in it is converted twice. */
function reporter(file: SchemaFile) {
  const diagnostics: Diagnostic[] = [];
  const report = (path: Path, message: string) => {
    const range = file.locate(path);
    if (!diagnostics.some((known) => known.message === message && known.start === range.start)) diagnostics.push({ message, ...range });
  };
  return { diagnostics, report };
}

const schemas = (converter: Converter): string => `export type Schemas = ${block([...converter.definitions].map(([name, type]) => `${propertyName(name)}: ${type}`))};`;

/**
 * The one route whose `{names}` are the schema's path parameters, or the candidates where several
 * are. Where none is, the first, whose names the client's types then report.
 */
function chosen(routes: Route[], parameters: ParameterDescriptor[]): Pick<OperationDescriptor, "route" | "candidates"> {
  const names = (all: string[]) => JSON.stringify([...new Set(all)].sort());
  const declared = names(parameters.filter((parameter) => parameter.in === "path").map(({ name }) => name));
  const fitting = routes.filter(({ path }) => names([...path.matchAll(/\{([^}]+)\}/g)].map((match) => match[1]!)) === declared);
  if (fitting.length > 1) return { candidates: fitting.map(({ path, method }) => `${method} ${path}`) };
  const route = fitting[0] ?? routes[0];
  return route ? { route } : {};
}

const block = (members: string[]): string => (members.length ? `{\n${members.map((member) => `  ${member};\n`).join("")}}` : "{}");

const isJson = (contentType: string): boolean => /^application\/(?:[^;]+\+)?json\b/.test(contentType);

function bodyKind(contentType: string): BodyKind {
  if (isJson(contentType)) return "json";
  if (contentType === "multipart/form-data") return "multipart";
  if (contentType === "application/x-www-form-urlencoded") return "urlencoded";
  return "raw";
}
