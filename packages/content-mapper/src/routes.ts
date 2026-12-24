// The routes `bin/rails action_controller_openapi:routes` writes: the paths and methods of each schema
// file, by its path from the Rails root. Every host gives a mapper a file's path and no options, so
// the routes are found from there: in the nearest directory above with a `config/openapi_routes.json`.
import { readFileSync } from "node:fs";
import { dirname, join, relative, sep } from "node:path";
import type { Method, Route } from "./client/types.ts";
import { isObject } from "./schema-to-ts.ts";

export const ROUTES_FILE = "config/openapi_routes.json";

/** Every place, nearest first, where the routes for a file in `directory` may be, down to the first that exists. */
export function routesFiles(directory: string): { paths: string[]; text: string | undefined } {
  const paths: string[] = [];
  for (let root = directory; ; root = dirname(root)) {
    const path = join(root, ROUTES_FILE);
    paths.push(path);
    const text = read(path);
    if (text !== undefined || dirname(root) === root) return { paths, text };
  }
}

const VERSION = 1;

/** The first route of a schema file, or undefined where none is written. Throws on a routes file it cannot read. */
export function routeOf(file: string): Route | undefined {
  const { paths, text } = routesFiles(dirname(file));
  if (text === undefined) return undefined;
  const path = paths.at(-1)!;
  const routes = parse(path, text)[relative(dirname(dirname(path)), file).split(sep).join("/")];
  if (routes === undefined) return undefined;
  if (!Array.isArray(routes)) throw unreadable(path);
  const route: unknown = routes[0];
  if (route === undefined) return undefined;
  if (!isObject(route) || typeof route.path !== "string" || !METHODS.has(route.method)) throw unreadable(path);
  return { path: route.path, method: route.method as Method };
}

const METHODS = new Set<unknown>(["GET", "POST", "PUT", "PATCH", "DELETE"] satisfies Method[]);

const unreadable = (path: string) => new Error(`${path} is not a routes file. Write it again with \`bin/rails action_controller_openapi:routes\`.`);

// One text is parsed once, however many schema files ask.
let last: { text: string; routes: Record<string, unknown> } | undefined;
function parse(path: string, text: string): Record<string, unknown> {
  if (last?.text === text) return last.routes;
  let file: unknown;
  try {
    file = JSON.parse(text);
  } catch {}
  if (!isObject(file)) throw unreadable(path);
  const { version, routes } = file;
  if (typeof version === "number" && version !== VERSION) {
    throw new Error(`${path} has version ${version}, and this action-controller-open-api reads version ${VERSION}. Update the older of the npm package and the gem, then run \`bin/rails action_controller_openapi:routes\`.`);
  }
  if (version !== VERSION || !isObject(routes)) throw unreadable(path);
  last = { text, routes };
  return routes;
}

function read(path: string): string | undefined {
  try {
    return readFileSync(path, "utf8");
  } catch (error) {
    const { code } = error as NodeJS.ErrnoException;
    if (code === "ENOENT" || code === "ENOTDIR") return undefined;
    throw error;
  }
}
