// The process tsc starts. It is the kit's (`kit/server.ts`) but for `openProject`, which tells tsc
// about the routes file and the common responses, so that an editor or `--watch` transforms the schema files again when it
// changes, and for the mappings of a module, which place a type error in an example. The kit has no
// place for either, and stays as it was copied: carry its changes over here.
import { createHash, randomUUID } from "node:crypto";
import { readFileSync } from "node:fs";
import { basename, dirname, join, relative, resolve } from "node:path";
import { commonResponsesFiles, commonResponsesIn } from "./common-files.ts";
import type { MappedResult } from "./emit.ts";
import type { Diagnostic } from "./kit/define.ts";
import { claims, javascript, mapper } from "./kit/run.ts";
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
    const { configFileName, compilerOptions } = (params ?? {}) as { configFileName?: string; compilerOptions?: CompilerOptions };
    if (!configFileName) return { configIdentity: randomUUID() };
    // tsc names no schema files here, so what to watch is searched for from the tsconfig.
    const { paths, text } = routesFiles(dirname(configFileName));
    const built = builtFiles(configFileName, compilerOptions ?? {});
    const common = commonResponsesIn(dirname(configFileName));
    // Of the files tsc may keep from its last build, the routes and common responses each one has now.
    const routes = built?.map((file) => routesFiles(dirname(file))).map((found) => [found.paths.at(-1), found.text ?? null]);
    const builtCommon = built?.map(commonResponsesFiles).map((found) => [found.paths.at(-1), found.text ?? null]);
    const identity = JSON.stringify([paths.at(-1), text ?? null, routes ?? randomUUID(), common.texts, builtCommon ?? null]);
    return { configIdentity: createHash("sha256").update(identity).digest("hex"), watchedFiles: [...paths, ...common.paths] };
  },
  async transform(params) {
    const { fileName, content } = params as { fileName: string; content: string };
    let result: MappedResult;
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
      mappings: mappings(content, result),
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

/** The mappings in the encoding `initialize` chose. */
function mappings(content: string, { code, mappings = [] }: MappedResult) {
  return mappings.map(([start, length, originalStart, originalLength, ...rest]) => {
    const virtual = range(code, start, length);
    const original = range(content, originalStart, originalLength);
    return [virtual.start, virtual.length, original.start, original.length, ...rest];
  });
}

type CompilerOptions = { tsBuildInfoFile?: string; outDir?: string; rootDir?: string };

/**
 * The schema files in the build info of an incremental build. tsc keeps what it found in them while
 * their own text and `configIdentity` stay the same. Undefined where the build info cannot be read:
 * the identity must then be a new one, so that nothing is kept.
 */
function builtFiles(configFileName: string, { tsBuildInfoFile, outDir, rootDir }: CompilerOptions): string[] | undefined {
  const name = `${configFileName.replace(/\.json$/, "")}.tsbuildinfo`;
  // Where tsc puts it.
  const path = tsBuildInfoFile ?? (!outDir ? name : rootDir ? resolve(outDir, relative(rootDir, name)) : join(outDir, basename(name)));
  try {
    const { fileNames } = JSON.parse(readFileSync(path, "utf8")) as { fileNames: string[] };
    return fileNames.map((file) => resolve(dirname(path), file)).filter(claims);
  } catch {
    return undefined;
  }
}
