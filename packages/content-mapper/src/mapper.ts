// The content mapper for the operation schemas of action_controller-open_api, the files beside a
// Rails app's views (`app/views/users/show.schema.yaml`). `.schema.json` is not here: TypeScript
// lets no mapper claim an extension that ends in `.json`.
import { basename } from "node:path";
import { emit, emitPartial } from "./emit.ts";
import { defineMapper } from "./kit/define.ts";
import { parse } from "./parse.ts";
import { routesOf } from "./routes.ts";
import type { Route } from "./client/types.ts";

/**
 * How many directories below `app/views` a file is. The gem refuses a partial outside of the view
 * path. No host tells a mapper what the view paths are, so elsewhere there is no limit here.
 */
function viewDepth(path: string): number {
  const [, below] = /^.*[\\/]app[\\/]views[\\/](.*)$/s.exec(path) ?? [];
  return below === undefined ? Infinity : below.split(/[\\/]/).length - 1;
}

export default defineMapper({
  name: "openapi",
  extensions: [".schema.yaml", ".schema.yml", ".schema.jsonc"],
  transform(source, path) {
    const file = parse(source, path);
    if (file.diagnostics.length) return { code: "export {};\n", diagnostics: file.diagnostics };
    if (basename(path).startsWith("_")) return emitPartial(file, viewDepth(path));
    let routes: Route[];
    try {
      routes = routesOf(path);
    } catch (error) {
      return { code: "export {};\n", diagnostics: [{ message: (error as Error).message, start: 0, length: 0 }] };
    }
    return emit(file, routes, viewDepth(path));
  },
});
