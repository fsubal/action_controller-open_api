// The kit's Vite plugin (`kit/vite.ts`), which also says that a schema file's module depends on the
// routes file: to Vite, which then loads it again when the routes change, and to Vitest, which keeps
// modules on disk across runs by the text of their own file alone.
import { dirname } from "node:path";
import { claims } from "./kit/run.ts";
import kit from "./kit/vite.ts";
import { routesFiles } from "./routes.ts";

type Vitest = { defineCacheKeyGenerator?(generator: (module: { id: string }) => string | undefined): void };

export default function contentMapper() {
  const plugin = kit();
  return {
    ...plugin,
    async load(this: { addWatchFile?(path: string): void } | void, id: string) {
      if (claims(id)) {
        const { paths, text } = routesFiles(dirname(id));
        if (text !== undefined) this?.addWatchFile?.(paths.at(-1)!);
      }
      return plugin.load(id);
    },
    configureVitest({ defineCacheKeyGenerator }: Vitest) {
      defineCacheKeyGenerator?.(({ id }) => (claims(id) ? (routesFiles(dirname(id)).text ?? "no routes") : undefined));
    },
  };
}
