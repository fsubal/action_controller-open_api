// The kit's Vite plugin (`kit/vite.ts`), which also says that a schema file's module depends on the
// routes file and the common responses: to Vite, which then loads it again when they change, and to
// Vitest, which keeps modules on disk across runs by the text of their own file alone.
import { existsSync } from "node:fs";
import { dirname } from "node:path";
import { commonResponsesFiles, commonResponsesWatched, isCommonResponses } from "./common-files.ts";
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
        const routes = routesFiles(dirname(id));
        for (const { paths, text } of [routes, commonResponsesFiles(id)]) if (text !== undefined) this?.addWatchFile?.(paths.at(-1)!);
        // Nor may the file exist yet, or a nearer one: Vite watches no missing file outside its root.
        // Where there is no `config` directory either, the watcher would take the one above it whole.
        server?.watcher.add([...routes.paths.filter((path) => existsSync(dirname(path))), ...commonResponsesWatched(id)]);
      }
      return plugin.load(id);
    },
    /** One of either was written, changed or removed, which every schema file below it may depend on. */
    hotUpdate<M extends Module>(this: Environment<M>, { file, modules }: HotUpdate<M>): M[] | undefined {
      const root = file.endsWith(`/${ROUTES_FILE}`) ? file.slice(0, -ROUTES_FILE.length) : isCommonResponses(file) ? `${dirname(file)}/` : undefined;
      if (root === undefined) return undefined;
      const below = [...this.environment.moduleGraph.idToModuleMap.values()].filter(({ id }) => id !== null && claims(id) && id.startsWith(root));
      return [...new Set([...modules, ...below])];
    },
    configureVitest({ defineCacheKeyGenerator }: Vitest) {
      defineCacheKeyGenerator?.(({ id }) => (claims(id) ? JSON.stringify([routesFiles(dirname(id)).text ?? null, commonResponsesFiles(id).text ?? null]) : undefined));
    },
  };
}
