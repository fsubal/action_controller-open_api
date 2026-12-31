// `_responses.schema.yaml`: the responses that every operation in its directory and below has, by
// status, unless the operation declares them itself. They are found and added as the gem's
// `CommonResponses` does; both are tested with `spec/fixtures/common_responses`.
//
// An operation's module takes their types from the file's own module, so problems inside it are
// reported once, there. Only the statuses, and how each is read, have to be known here.
import { dirname, relative, sep } from "node:path";
import { commonResponsesFiles } from "./common-files.ts";
import { parse } from "./parse.ts";
import { isObject, type Json } from "./schema-to-ts.ts";

/** The common responses of an operation, and how its module imports theirs. */
export type CommonResponses = { from: string; responses: Json };

/** Those for the operation in `file`. Throws where they can't be read, as the gem does. */
export function commonResponsesOf(file: string): CommonResponses | undefined {
  const { paths, text } = commonResponsesFiles(file);
  if (text === undefined) return undefined;
  const path = paths.at(-1)!;
  if (path.endsWith(".json")) throw new Error(`TypeScript can't read ${path}. Rename it to .schema.jsonc.`);
  const { value, diagnostics } = parse(text, path);
  const problem = diagnostics[0]?.message ?? problemOf(value);
  if (problem !== undefined) throw new Error(`${path}: ${problem}`);
  const from = relative(dirname(file), path).split(sep).join("/");
  return { from: from.startsWith("../") ? from : `./${from}`, responses: byStatus(value as Json) };
}

const STATUS = /^([1-5](\d\d|XX)|default)$/;

/** Why the content of a file can't be common responses. */
export function problemOf(content: unknown): string | undefined {
  if (!isObject(content)) return "Expected responses by status, or {} for none.";
  for (const [status, response] of Object.entries(byStatus(content))) {
    if (!STATUS.test(status)) return `"${status}" is not a status, such as 404, 4XX or default.`;
    if (response !== null && !isObject(response)) return `The response ${status} is not an object.`;
  }
  return undefined;
}

export const byStatus = (content: Json): Json => Object.fromEntries(Object.entries(content).filter(([key]) => !key.startsWith("x-")));

/** The statuses that an operation's own responses don't cover. `4XX` covers its statuses, and `default` covers all. */
export const missingFrom = (own: Json, common: Json): string[] =>
  Object.keys(common).filter((status) => ![status, `${status[0]}XX`, "default"].some((key) => Object.hasOwn(own, key)));
