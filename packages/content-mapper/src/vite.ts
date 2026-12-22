// The kit's Vite plugin (`kit/vite.ts`), which also says that a schema file's module depends on the
// routes file: to Vite, which then loads it again when the routes change, and to Vitest, which keeps
// modules on disk across runs by the text of their own file alone.
import { existsSync } from "node:fs";
import { dirname } from "node:path";
import { claims } from "./kit/run.ts";
import kit from "./kit/vite.ts";
import { ROUTES_FILE, routesFiles } from "./routes.ts";

type Server = { watcher: { add(paths: string[]): unknown } };
type Module = { id: string | null };
type HotUpdate<M> = { file: string; modules: M[] };
type Environment<M> = { environment: { moduleGraph: { idToModuleMap: Map<string, M> } } };
type Vitest = { defineCacheKeyGenerator?(generator: (module: { id: string }) => string | undefined): void };

export default function contentMapper() {
  const plugin = kit();
  let server: Server | undefined;
  return {
    ...plugin,
    configureServer(started: Server) {
      server = started;
    },
    async load(this: { addWatchFile?(path: string): void } | void, id: string) {
      if (claims(id)) {
        const { paths, text } = routesFiles(dirname(id));
        if (text !== undefined) this?.addWatchFile?.(paths.at(-1)!);
        // Nor may the file exist yet, or a nearer one: Vite watches no missing file outside its root.
        // Where there is no `config` directory either, the watcher would take the one above it whole.
        server?.watcher.add(paths.filter((path) => existsSync(dirname(path))));
      }
      return plugin.load(id);
    },
    /** A routes file was written, changed or removed: every schema file below it may have another route. */
    hotUpdate<M extends Module>(this: Environment<M>, { file, modules }: HotUpdate<M>): M[] | undefined {
      if (!file.endsWith(`/${ROUTES_FILE}`)) return undefined;
      const root = file.slice(0, -ROUTES_FILE.length);
      const below = [...this.environment.moduleGraph.idToModuleMap.values()].filter(({ id }) => id !== null && claims(id) && id.startsWith(root));
      return [...new Set([...modules, ...below])];
    },
    configureVitest({ defineCacheKeyGenerator }: Vitest) {
      defineCacheKeyGenerator?.(({ id }) => (claims(id) ? (routesFiles(dirname(id)).text ?? "no routes") : undefined));
    },
  };
}
