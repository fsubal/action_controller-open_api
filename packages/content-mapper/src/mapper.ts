// The content mapper for the operation schemas of action_controller-open_api, the files beside a
// Rails app's views (`app/views/users/show.schema.yaml`). `.schema.json` is not here: TypeScript
// lets no mapper claim an extension that ends in `.json`.
import { basename } from "node:path";
import { isCommonResponses, viewDepth } from "./common-files.ts";
import { commonResponsesOf, type CommonResponses } from "./common-responses.ts";
import { emit, emitCommonResponses, emitPartial } from "./emit.ts";
import { defineMapper } from "./kit/define.ts";
import { parse } from "./parse.ts";
import { routesOf } from "./routes.ts";
import type { Route } from "./client/types.ts";

export default defineMapper({
  name: "openapi",
  extensions: [".schema.yaml", ".schema.yml", ".schema.jsonc"],
  transform(source, path) {
    const file = parse(source, path);
    if (file.diagnostics.length) return { code: "export {};\n", diagnostics: file.diagnostics };
    if (isCommonResponses(path)) return emitCommonResponses(file, viewDepth(path));
    if (basename(path).startsWith("_")) return emitPartial(file, viewDepth(path));
    let routes: Route[];
    let common: CommonResponses | undefined;
    try {
      routes = routesOf(path);
      common = commonResponsesOf(path);
    } catch (error) {
      return { code: "export {};\n", diagnostics: [{ message: (error as Error).message, start: 0, length: 0 }] };
    }
    return emit(file, routes, viewDepth(path), common);
  },
});
