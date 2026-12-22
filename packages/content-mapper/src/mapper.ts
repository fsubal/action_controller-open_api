// The content mapper for the operation schemas of action_controller-open_api, the files beside a
// Rails app's views (`app/views/users/_show.schema.yaml`). `.schema.json` is not here: TypeScript
// lets no mapper claim an extension that ends in `.json`.
import { emit } from "./emit.ts";
import { defineMapper } from "./kit/define.ts";
import { parse } from "./parse.ts";
import { routeOf } from "./routes.ts";
import type { Route } from "./client/types.ts";

export default defineMapper({
  name: "openapi",
  extensions: [".schema.yaml", ".schema.yml", ".schema.jsonc"],
  transform(source, path) {
    const file = parse(source, path);
    if (file.diagnostics.length) return { code: "export {};\n", diagnostics: file.diagnostics };
    let route: Route | undefined;
    try {
      route = routeOf(path);
    } catch (error) {
      return { code: "export {};\n", diagnostics: [{ message: (error as Error).message, start: 0, length: 0 }] };
    }
    return emit(file, route);
  },
});
