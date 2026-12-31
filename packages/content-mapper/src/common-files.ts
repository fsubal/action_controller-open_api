// Where the common responses (`common-responses.ts`) of a schema file are. The hosts use it to follow
// changes, so it needs no parser.
import { readdirSync, readFileSync, statSync } from "node:fs";
import { basename, dirname, join } from "node:path";

const NAME = "_responses.schema";
// In the gem's order.
const FILES = [".json", ".jsonc", ".yaml", ".yml"].map((extension) => `${NAME}${extension}`);

export const isCommonResponses = (path: string): boolean => FILES.includes(basename(path));

/**
 * How many directories below `app/views` a file is. The gem looks nowhere outside of the view path.
 * No host tells a mapper what the view paths are, so elsewhere there is no limit here.
 */
export function viewDepth(path: string): number {
  const [, below] = /^.*[\\/]app[\\/]views[\\/](.*)$/s.exec(path) ?? [];
  return below === undefined ? Infinity : below.split(/[\\/]/).length - 1;
}

/** Every place, nearest first, where the common responses for `file` may be, down to the first that exists. */
export function commonResponsesFiles(file: string): { paths: string[]; text: string | undefined } {
  const paths: string[] = [];
  let directory = dirname(file);
  for (let depth = viewDepth(file); ; depth--) {
    for (const name of FILES) {
      const path = join(directory, name);
      paths.push(path);
      const text = read(path);
      if (text !== undefined) return { paths, text };
    }
    if (depth <= 0 || dirname(directory) === directory) return { paths, text: undefined };
    directory = dirname(directory);
  }
}

/**
 * What Vite's watcher has to be given to notice that the common responses for `file` appear. Except
 * on macOS it follows only one missing file in each directory, and there are several names for this
 * one, so it gets the whole `app/views`. Elsewhere, where that might be the whole disk, it gets the
 * files, and may miss a new one.
 */
export function commonResponsesWatched(file: string): string[] {
  const depth = viewDepth(file);
  if (depth === Infinity) return commonResponsesFiles(file).paths;
  return [join(dirname(file), ...Array<string>(depth).fill(".."))];
}

/** Every place below the nearest `app/views` above `directory` where there may be some, and the texts of those that exist. */
export function commonResponsesIn(directory: string): { paths: string[]; texts: [path: string, text: string][] } {
  for (let root = directory; ; root = dirname(root)) {
    const views = join(root, "app/views");
    if (statSync(views, { throwIfNoEntry: false })?.isDirectory()) {
      const directories = readdirSync(views, { recursive: true, withFileTypes: true }).filter((entry) => entry.isDirectory()).map((entry) => join(entry.parentPath, entry.name));
      const paths = [views, ...directories].sort().flatMap((path) => FILES.map((name) => join(path, name)));
      return { paths, texts: paths.flatMap((path): [string, string][] => ((text) => (text === undefined ? [] : [[path, text]]))(read(path))) };
    }
    if (dirname(root) === root) return { paths: [], texts: [] };
  }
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
