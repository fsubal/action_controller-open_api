// The kit's webpack loader (`kit/webpack.ts`), which Turbopack takes too. It also names the routes
// file as a dependency, so that neither a watching build nor a cache on disk keeps a module whose
// route has changed, or has been written since.
import { dirname } from "node:path";
import kit from "./kit/webpack.ts";
import { routesFiles } from "./routes.ts";

type LoaderContext = ThisParameterType<typeof kit> & { addDependency?(path: string): void; addMissingDependency?(path: string): void };

export default function contentMapperLoader(this: LoaderContext, source: string): void {
  const { paths, text } = routesFiles(dirname(this.resourcePath));
  const found = text === undefined ? undefined : paths.pop()!;
  if (found !== undefined) this.addDependency?.(found);
  for (const path of paths) this.addMissingDependency?.(path);
  kit.call(this, source);
}
