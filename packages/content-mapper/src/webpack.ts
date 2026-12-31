// The kit's webpack loader (`kit/webpack.ts`), which Turbopack takes too. It also names the routes
// file and the common responses as dependencies, so that neither a watching build nor a cache on disk
// keeps a module for which either has changed, or has been written since.
import { dirname } from "node:path";
import { commonResponsesFiles } from "./common-files.ts";
import kit from "./kit/webpack.ts";
import { routesFiles } from "./routes.ts";

type LoaderContext = ThisParameterType<typeof kit> & { addDependency?(path: string): void; addMissingDependency?(path: string): void };

export default function contentMapperLoader(this: LoaderContext, source: string): void {
  for (const { paths, text } of [routesFiles(dirname(this.resourcePath)), commonResponsesFiles(this.resourcePath)]) {
    const found = text === undefined ? undefined : paths.pop()!;
    if (found !== undefined) this.addDependency?.(found);
    for (const path of paths) this.addMissingDependency?.(path);
  }
  kit.call(this, source);
}
