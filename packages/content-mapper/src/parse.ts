// Reads a schema file into plain data the way the gem's `SchemaFile` does, keeping where each value
// is in the text. `spec/fixtures/schema_files` holds files that both sides are tested to read alike.
import { findNodeAtLocation, getNodeValue, parseTree, printParseErrorCode, type ParseError } from "jsonc-parser";
import { isAlias, isMap, isScalar, isSeq, parseDocument, visit, type Node } from "yaml";
import type { Diagnostic } from "./kit/define.ts";

export type Path = readonly (string | number)[];
export type Range = { start: number; length: number };

export type SchemaFile = {
  value: unknown;
  diagnostics: Diagnostic[];
  /** Where the value at `path` is, or the nearest value around it that is in the text. */
  locate(path: Path): Range;
};

export function parse(source: string, path: string): SchemaFile {
  return path.endsWith(".jsonc") ? parseJsonc(source) : parseYaml(source);
}

function parseJsonc(source: string): SchemaFile {
  const errors: ParseError[] = [];
  const root = parseTree(source, errors, { allowTrailingComma: true });
  return {
    value: root && getNodeValue(root),
    diagnostics: errors.map((e) => ({ message: `Invalid JSONC: ${printParseErrorCode(e.error)}`, start: e.offset, length: e.length })),
    locate(path) {
      for (let end = path.length; root && end >= 0; end--) {
        const node = findNodeAtLocation(root, path.slice(0, end));
        if (node) return { start: node.offset, length: node.length };
      }
      return { start: 0, length: 0 };
    },
  };
}

function parseYaml(source: string): SchemaFile {
  // Ruby's Psych reads YAML 1.1, where `yes` and `off` are booleans, and lets a repeated key win.
  const document = parseDocument(source, { version: "1.1", uniqueKeys: false });
  const diagnostics: Diagnostic[] = document.errors.map((e) => ({ message: `Invalid YAML: ${e.message.split("\n")[0]!.replace(/ at line \d+, column \d+:$/, "")}`, start: e.pos[0], length: e.pos[1] - e.pos[0] }));
  const report = (node: Node, message: string) => diagnostics.push({ message, ...rangeOf(node) });
  visit(document, {
    // Keys are strings as they are written, where YAML 1.1 has `no` as a boolean and `200` as a number.
    Pair(_, { key }) {
      if (isScalar(key) && key.type === "PLAIN" && key.source !== undefined && key.source !== "<<") key.value = key.source;
    },
    // The gem loads YAML with `safe_load`, which raises on both of these.
    Alias: (_, node) => void report(node, "YAML aliases are not supported by action_controller-open_api. Use $defs and $ref."),
    Scalar(_, node) {
      if (node.value instanceof Date) report(node, "An unquoted date is not supported by action_controller-open_api. Quote it.");
      // YAML 1.1 has `y` and `n` as booleans too, which Psych leaves as strings.
      if (typeof node.value === "boolean" && /^[yn]$/i.test(node.source ?? "")) node.value = node.source;
    },
  });
  return {
    value: diagnostics.length ? undefined : document.toJS(),
    diagnostics,
    locate(path) {
      let node: unknown = document.contents;
      let found = node;
      for (const key of path) {
        if (isMap(node)) node = node.items.findLast((pair) => isScalar(pair.key) && String(pair.key.value) === String(key))?.value;
        else if (isSeq(node)) node = node.items[Number(key)];
        else break;
        if (!node) break;
        found = node;
      }
      return isMap(found) || isSeq(found) || isScalar(found) || isAlias(found) ? rangeOf(found) : { start: 0, length: 0 };
    },
  };
}

function rangeOf(node: Node): Range {
  const [start, end] = node.range ?? [0, 0];
  return { start, length: end - start };
}
