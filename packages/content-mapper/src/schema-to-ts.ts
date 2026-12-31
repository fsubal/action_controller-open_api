// JSON Schema, as the gem validates with it, to the text of a TypeScript type. A keyword with no
// counterpart in types (`minimum`, `pattern`, `if`) is ignored, which leaves the type wider.
import { posix } from "node:path";
import type { Path } from "./parse.ts";

export type Json = { [key: string]: unknown };

export const isObject = (value: unknown): value is Json => typeof value === "object" && value !== null && !Array.isArray(value);

/** A property name as TypeScript writes one. */
export const propertyName = (name: string): string => (/^[A-Za-z_$][\w$]*$/.test(name) ? name : JSON.stringify(name));

/** The names in `$defs`, and the key of `Schemas` each one is written under. */
type Scope = ReadonlyMap<string, string>;
type Definition = { schema: unknown; path: Path; scope: Scope };

/** Converts an operation's schemas, collecting each `$defs` entry as a member of `Schemas`. */
export class Converter {
  readonly #definitions = new Map<string, string>();
  readonly #sources = new Map<string, Definition>();
  /** The key of a definition as a form has it, by its own key. */
  readonly #forms = new Map<string, string>();
  /** The partials referred to, by their path from this file, and the types taken from each. */
  readonly #partials = new Map<string, Set<string>>();
  readonly #scope: Scope;
  readonly #viewDepth: number;
  readonly #inPartial: boolean;
  readonly #report: (path: Path, message: string) => void;

  /** `viewDepth` is how many directories up from the file a partial may be, and `inPartial` whether the file is one. */
  constructor(defs: unknown, report: (path: Path, message: string) => void, viewDepth = Infinity, inPartial = false) {
    this.#report = report;
    this.#viewDepth = viewDepth;
    this.#inPartial = inPartial;
    this.#scope = this.#define(defs, ["$defs"], new Map());
  }

  /** The members of `Schemas`: every definition, under its key. */
  get definitions(): ReadonlyMap<string, string> {
    return this.#definitions;
  }

  /** The statements that import the types of the partials. */
  get imports(): string[] {
    return [...this.#partials].map(([from, names], index) => {
      const members = [...names].map((name) => `${name} as ${name.replace("Schema", `Partial${index}`)}`);
      return `import type { ${members.join(", ")} } from ${JSON.stringify(from)};`;
    });
  }

  /**
   * The type of a parameter, a body or a response. Like the gem, it lets the schema's own `$defs`
   * add to the operation's and shadow them. In a form, a `format: binary` string is a file.
   */
  type(schema: unknown, path: Path, form = false): string {
    const own = isObject(schema) ? this.#define(schema.$defs, [...path, "$defs"], this.#scope) : this.#scope;
    return this.#convert(schema, path, own, form);
  }

  #define(defs: unknown, path: Path, outer: Scope): Scope {
    if (!isObject(defs)) return outer;
    const scope = new Map(outer);
    for (const name of Object.keys(defs)) {
      const key = this.#reserve(name);
      this.#sources.set(key, { schema: defs[name], path: [...path, name], scope });
      scope.set(name, key);
    }
    for (const [name, schema] of Object.entries(defs)) this.#definitions.set(scope.get(name)!, this.#convert(schema, [...path, name], scope, false));
    return scope;
  }

  /** A free key of `Schemas`, held before its type is converted, since definitions refer to each other. */
  #reserve(name: string): string {
    let key = name;
    for (let n = 2; this.#definitions.has(key); n++) key = `${name}${n}`;
    this.#definitions.set(key, "unknown");
    return key;
  }

  /** The key a form refers to a definition by: one of its own, `<name>Form`, where the definition has a file in it. */
  #formKey(key: string): string {
    const known = this.#forms.get(key);
    if (known !== undefined) return known;
    const source = this.#sources.get(key)!;
    if (!this.#hasFile(source.schema, source.scope, new Set([key]))) return key;
    const formKey = this.#reserve(`${key}Form`);
    this.#forms.set(key, formKey);
    this.#definitions.set(formKey, this.#convert(source.schema, source.path, source.scope, true));
    return formKey;
  }

  #hasFile(value: unknown, scope: Scope, seen: Set<string>): boolean {
    if (Array.isArray(value)) return value.some((item) => this.#hasFile(item, scope, seen));
    if (!isObject(value)) return false;
    if (value.format === "binary") return true;
    // What a partial has is not known here. Its type for forms is right in either case.
    if (typeof value.$ref === "string" && partialIn(value.$ref, this.#viewDepth)?.path !== undefined) return true;
    const key = typeof value.$ref === "string" ? scope.get(definitionName(value.$ref) ?? "") : undefined;
    if (key !== undefined && !seen.has(key)) {
      const source = this.#sources.get(key)!;
      if (this.#hasFile(source.schema, source.scope, seen.add(key))) return true;
    }
    return Object.values(value).some((child) => this.#hasFile(child, scope, seen));
  }

  #convert(schema: unknown, path: Path, scope: Scope, form: boolean): string {
    if (schema === false) return "never";
    if (!isObject(schema)) return "unknown";
    // The gem moves a partial's definitions to the operation, where an `$id` would hide them.
    if (this.#inPartial && typeof schema.$id === "string") this.#report([...path, "$id"], "A partial can have no $id. It is referred to by its path.");
    const each = (key: string) => (Array.isArray(schema[key]) ? (schema[key] as unknown[]).map((s, i) => this.#convert(s, [...path, key, i], scope, form)) : []);

    // Every keyword holds at once, so each gives one side of an intersection.
    const parts = [...each("allOf")];
    if (typeof schema.$ref === "string") parts.push(this.#reference(schema.$ref, [...path, "$ref"], scope, form));
    for (const key of ["oneOf", "anyOf"]) if (Array.isArray(schema[key])) parts.push(union(each(key)));

    if ("const" in schema) parts.push(literal(schema.const));
    else if (Array.isArray(schema.enum)) parts.push(union(schema.enum.map(literal)));
    else {
      const types = Array.isArray(schema.type) ? schema.type : schema.type !== undefined ? [schema.type] : isObject(schema.properties) ? ["object"] : [];
      // Beside a composition, a bare `type: object` says nothing the other parts don't.
      const bare = types.length === 1 && types[0] === "object" && !isObject(schema.properties) && schema.additionalProperties === undefined;
      if (types.length && !(bare && parts.length)) parts.push(union(types.map((type) => this.#ofType(type, schema, path, scope, form))));
    }

    return intersection(parts);
  }

  #reference(ref: string, path: Path, scope: Scope, form: boolean): string {
    const partial = partialIn(ref, this.#viewDepth);
    if (partial?.path !== undefined) return this.#partial(partial.path, form);
    if (partial) {
      this.#report(path, `Unsupported $ref "${ref}". ${partial.problem}`);
      return "unknown";
    }
    const name = definitionName(ref);
    const key = name === undefined ? undefined : scope.get(name);
    if (name === undefined) this.#report(path, `Unsupported $ref "${ref}". action_controller-open_api resolves only "#/$defs/<name>" and partials, as in "./_user.schema.yaml".`);
    else if (key === undefined) this.#report(path, `"${name}" is not defined in $defs.`);
    else return `Schemas[${JSON.stringify(form ? this.#formKey(key) : key)}]`;
    return "unknown";
  }

  #partial(path: string, form: boolean): string {
    const names = this.#partials.get(path) ?? new Set();
    this.#partials.set(path, names.add(form ? "SchemaForm" : "Schema"));
    return `Partial${[...this.#partials.keys()].indexOf(path)}${form ? "Form" : ""}`;
  }

  #ofType(type: unknown, schema: Json, path: Path, scope: Scope, form: boolean): string {
    switch (type) {
      case "string":
        return form && schema.format === "binary" ? "Blob" : "string";
      case "integer":
      case "number":
        return "number";
      case "boolean":
        return "boolean";
      case "null":
        return "null";
      case "array":
        // Which of `prefixItems` are there depends on the length, so a tuple would promise too much.
        return schema.items === undefined || schema.prefixItems !== undefined ? "unknown[]" : `(${this.#convert(schema.items, [...path, "items"], scope, form)})[]`;
      case "object":
        return this.#object(schema, path, scope, form);
      default:
        return "unknown";
    }
  }

  #object(schema: Json, path: Path, scope: Scope, form: boolean): string {
    const properties = isObject(schema.properties) ? schema.properties : {};
    const required = new Set(Array.isArray(schema.required) ? schema.required.map(String) : []);
    const members = Object.entries(properties).map(
      ([name, property]) => `${propertyName(name)}${required.has(name) ? "" : "?"}: ${this.#convert(property, [...path, "properties", name], scope, form)}`,
    );
    for (const name of required) if (!Object.hasOwn(properties, name)) members.push(`${propertyName(name)}: unknown`);

    const rest = schema.additionalProperties;
    if (members.length === 0) members.push(`[key: string]: ${rest === undefined ? "unknown" : this.#convert(rest, [...path, "additionalProperties"], scope, form)}`);
    // An index signature must admit every named property, so beside those it is `unknown`.
    else if (rest === true || isObject(rest)) members.push("[key: string]: unknown");
    return `{ ${members.join("; ")} }`;
  }
}

/**
 * The partial that a reference such as `./_user.schema.yaml` names, by its path from the file, or why
 * the reference can't be used. Undefined for a reference to anything but a schema file. Whether the
 * partial exists is for tsc to say, which notices when that changes.
 */
function partialIn(ref: string, viewDepth: number): { path: string; problem?: undefined } | { path?: undefined; problem: string } | undefined {
  const [file = "", fragment] = ref.split(/#(.*)/s);
  if (/^[a-z][a-z\d+.-]*:/i.test(file) || !/\.schema\.(?:jsonc?|ya?ml)$/.test(file)) return undefined;
  if (fragment !== undefined) return { problem: "A partial can be referred to only as a whole." };
  if (file.startsWith("/")) return { problem: "A partial's path is relative to the file that refers to it." };
  const path = posix.normalize(file.replace(/(?:%[\da-f]{2})+/gi, decodeBytes));
  if (!posix.basename(path).startsWith("_")) return { problem: "A partial's name has a leading underscore." };
  if (/^_responses\.schema\./.test(posix.basename(path))) return { problem: "It holds common responses, not a schema." };
  if (path.split("/").filter((part) => part === "..").length > viewDepth) return { problem: "A partial must be in the same app/views as the file that refers to it." };
  if (path.endsWith(".json")) return { problem: "TypeScript can't read a partial in .schema.json. Rename it to .schema.jsonc." };
  return { path: path.startsWith("../") ? path : `./${path}` };
}

/**
 * The `<name>` of `#/$defs/<name>`, the only reference within a file that the gem resolves. A reference is a URI, so
 * `#/$defs/My%20User` is `My User`.
 */
const definitionName = (ref: string): string | undefined => {
  const name = /^#\/(?:\$|%24)defs\/([^/]+)$/.exec(ref)?.[1];
  return name?.replace(/(?:%[\da-f]{2})+/gi, decodeBytes).replaceAll("~1", "/").replaceAll("~0", "~");
};

function decodeBytes(encoded: string): string {
  try {
    return decodeURIComponent(encoded);
  } catch {
    return encoded; // not UTF-8, so the name of no definition
  }
}

export function union(types: string[]): string {
  const distinct = [...new Set(types)];
  if (distinct.includes("unknown")) return "unknown";
  return distinct.length > 1 ? `(${distinct.join(" | ")})` : (distinct[0] ?? "never");
}

function intersection(types: string[]): string {
  const distinct = [...new Set(types)].filter((type) => type !== "unknown");
  return distinct.length > 1 ? `(${distinct.join(" & ")})` : (distinct[0] ?? "unknown");
}

function literal(value: unknown): string {
  if (Array.isArray(value)) return `[${value.map(literal).join(", ")}]`;
  if (isObject(value)) return `{ ${Object.entries(value).map(([name, v]) => `${JSON.stringify(name)}: ${literal(v)}`).join("; ")} }`;
  return JSON.stringify(value);
}
