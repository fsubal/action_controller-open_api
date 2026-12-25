// The examples of a file as an export of its module. Each has the type of its schema, so tsc
// reports one that no longer fits, and the mappings let it do so where the example is written.
import type { Path, SchemaFile } from "./parse.ts";
import { isObject, type Json } from "./schema-to-ts.ts";

/** `[start, length]` in the module, `[start, length]` in the schema file, the kind and the editor features, as tsc takes it. */
export type Mapping = [start: number, length: number, originalStart: number, originalLength: number, kind: number, features: number];
export type Example = { name: string; type: string; value: unknown; path: Path };

/** The span stands for the other as a whole, though their texts differ. */
const ATOM = 1;
const NO_FEATURES = 0;

/**
 * The examples of a body or a response: those in `examples`, or else `example`, named `default`, or
 * else those in the schema's own `examples`, a list, named by their index.
 */
export function examplesOf(media: Json, path: Path, object: (value: unknown, path: Path) => Json): Omit<Example, "type">[] {
  if (isObject(media.examples)) {
    return Object.entries(media.examples).flatMap(([name, example]) => {
      const at = [...path, "examples", name];
      const { value } = object(example, at);
      // One with an `externalValue` has its value elsewhere.
      return value === undefined ? [] : [{ name, value, path: [...at, "value"] }];
    });
  }
  if (media.example !== undefined) return [{ name: "default", value: media.example, path: [...path, "example"] }];
  if (!isObject(media.schema) || !Array.isArray(media.schema.examples)) return [];
  return media.schema.examples.map((value, index) => ({ name: String(index), value, path: [...path, "schema", "examples", index] }));
}

/** Writes an `export const examples`, whose mappings are positions in `code`. */
export class ExamplesWriter {
  code: string;
  readonly mappings: Mapping[] = [];
  readonly #locate: SchemaFile["locate"];

  constructor(code: string, locate: SchemaFile["locate"]) {
    this.code = code;
    this.#locate = locate;
  }

  operation(body: Example[], responses: [status: string, examples: Example[]][]): void {
    const types = (examples: Example[]) => `{ ${examples.map(({ name, type }) => `${JSON.stringify(name)}: ${type}`).join("; ")} }`;
    this.code += `export const examples: { body: ${types(body)}; responses: { ${responses.map(([status, examples]) => `${JSON.stringify(status)}: ${types(examples)}`).join("; ")} } } = { "body": `;
    this.#named(body);
    this.code += `, "responses": { `;
    for (const [status, examples] of responses) {
      this.code += `${JSON.stringify(status)}: `;
      this.#named(examples);
      this.code += ", ";
    }
    this.code += "} };\n";
  }

  /** A partial's, which are the list that they are in the schema. */
  partial(examples: unknown[]): void {
    // A tuple, so that `examples[0]` is there under `noUncheckedIndexedAccess` too.
    this.code += `export const examples: [${examples.map(() => "Schema").join(", ")}] = `;
    this.#value(examples, ["examples"]);
    this.code += ";\n";
  }

  #named(examples: Example[]): void {
    this.code += "{ ";
    for (const { name, value, path } of examples) this.#member(name, value, path);
    this.code += "}";
  }

  /** tsc reports a missing or an unknown property at a name. */
  #member(name: string, value: unknown, path: Path): void {
    // Written plainly, `__proto__` would set the object's prototype.
    this.#mapped(name === "__proto__" ? '["__proto__"]' : JSON.stringify(name), path);
    this.code += ": ";
    this.#value(value, path);
    this.code += ", ";
  }

  #value(value: unknown, path: Path): void {
    if (Array.isArray(value)) {
      this.#mapped("[", path);
      value.forEach((item, index) => {
        this.#value(item, [...path, index]);
        this.code += ", ";
      });
      this.#mapped("]", path);
    } else if (isObject(value)) {
      this.#mapped("{", path);
      for (const [name, member] of Object.entries(value)) this.#member(name, member, [...path, name]);
      this.#mapped("}", path);
    } else this.#mapped(JSON.stringify(value), path);
  }

  #mapped(text: string, path: Path): void {
    const { start, length } = this.#locate(path);
    this.mappings.push([this.code.length, text.length, start, length, ATOM, NO_FEATURES]);
    this.code += text;
  }
}
