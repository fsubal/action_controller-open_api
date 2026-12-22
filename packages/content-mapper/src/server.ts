// The process tsc starts. It is the kit's (`kit/server.ts`) but for `openProject`, which tells tsc
// about the routes file, so that an editor or `--watch` transforms the schema files again when it
// changes. The kit has no place for that, and stays as it was copied: carry its changes over here.
import { createHash } from "node:crypto";
import { dirname } from "node:path";
import type { Diagnostic, Result } from "./kit/define.ts";
import { javascript, mapper } from "./kit/run.ts";
import { serve } from "./kit/rpc.ts";
import { routesFiles } from "./routes.ts";

let utf8 = false;

serve({
  initialize(params) {
    const { protocolVersion, positionEncodings } = (params ?? {}) as { protocolVersion?: number; positionEncodings?: string[] };
    utf8 = positionEncodings !== undefined && !positionEncodings.includes("utf-16");
    return { protocolVersion: protocolVersion ?? 1, positionEncoding: utf8 ? "utf-8" : "utf-16", diagnosticSource: mapper.name };
  },
  openProject(params) {
    const { configFileName } = (params ?? {}) as { configFileName?: string };
    // The schema files are not known yet, so the search starts at the tsconfig.
    const { paths, text } = configFileName ? routesFiles(dirname(configFileName)) : { paths: [], text: undefined };
    return { configIdentity: createHash("sha256").update(JSON.stringify([paths.at(-1), text ?? null])).digest("hex"), watchedFiles: paths };
  },
  async transform(params) {
    const { fileName, content } = params as { fileName: string; content: string };
    let result: Result;
    try {
      result = await mapper.transform(content, fileName);
    } catch (error) {
      result = { code: "export {};\n", diagnostics: [{ message: `transform threw: ${error instanceof Error ? error.message : String(error)}`, start: 0, length: 0 }] };
    }
    const diagnostics: Diagnostic[] = [...(result.diagnostics ?? [])];
    try {
      javascript(result.code);
    } catch (error) {
      if ((error as { code?: string }).code === "ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX") {
        diagnostics.push({ message: `The module this file becomes cannot run: ${(error as Error).message.split("\n")[0]}`, start: 0, length: 0 });
      }
    }
    return {
      extension: ".ts",
      text: result.code,
      diagnostics: diagnostics.map((d) => ({ messageText: d.message, code: d.code ?? 1, ...range(content, d.start, d.length) })),
    };
  },
  closeProject() {
    return {};
  },
});

/** A range of string indices, kept inside the file, in the encoding `initialize` chose. */
function range(content: string, start: number, length: number): { start: number; length: number } {
  const from = Math.min(Math.max(start, 0), content.length);
  const to = Math.min(from + Math.max(length, 0), content.length);
  if (!utf8) return { start: from, length: to - from };
  const bytes = (text: string) => Buffer.byteLength(text, "utf8");
  return { start: bytes(content.slice(0, from)), length: bytes(content.slice(from, to)) };
}
