// A typed `fetch` for the operations that schema files describe.
import { ApiError, UnexpectedStatusError, type ErrorOf } from "./errors.ts";
import { formData, searchParams } from "./params.ts";
import type { CallArgs, CheckedPath, Method, Operation, OperationTypes, Reply, RequestOptions, ResponseKind, Result, Routed } from "./types.ts";

export { ApiError, UnexpectedStatusError };
export type { CallArgs, ErrorOf, Method, Operation, OperationTypes, Reply, RequestOptions, Result };

export type ClientOptions = {
  /** Put before every path, such as `https://api.example.com`. */
  baseUrl?: string;
  /** Sent with every request. A function runs for each one, as a CSRF token needs. */
  headers?: HeadersInit | (() => HeadersInit | Promise<HeadersInit>);
  fetch?: typeof fetch;
};

export type Endpoint<T extends OperationTypes> = {
  /** Resolves with any response the schema declares, 2xx or not, and rejects on any other. */
  (...args: CallArgs<T>): Promise<Result<T>>;
  /** Whether `error` is what `unwrap` threw for a response of this endpoint. */
  isError(error: unknown): error is ErrorOf<Result<T>>;
};

const JSON_TYPE = /^application\/(?:[^;]+\+)?json\b/i;

type AnyArgs = { path?: Record<string, unknown>; query?: object; header?: Record<string, unknown>; body?: unknown };

export function createClient(client: ClientOptions = {}) {
  function endpoint<T extends OperationTypes>(path: string, method: Method, operation: Operation<T>): Endpoint<T> {
    const answered = new WeakSet<Response>();

    const call = async (args: AnyArgs = {}, options: RequestOptions = {}) => {
      const headers = new Headers(typeof client.headers === "function" ? await client.headers() : client.headers);
      // Without it Rails would take `*/*` and choose the format itself.
      if (!headers.has("Accept") && Object.values(operation.responses).some((kind) => kind === "json" || kind === "negotiated")) headers.set("Accept", "application/json");
      for (const { name, in: location } of operation.parameters) {
        const value = args.header?.[name];
        if (location === "header" && value !== undefined && value !== null) headers.set(name, String(value));
      }
      const body = args.body === undefined ? undefined : encode(operation, args.body, headers);
      new Headers(options.headers).forEach((value, name) => headers.set(name, value));

      const query = searchParams(args.query ?? {}).toString();
      const url = `${client.baseUrl ?? ""}${expand(path, args.path ?? {})}${query && `?${query}`}`;
      const response = await (client.fetch ?? fetch)(url, { ...options, method, headers, ...(body !== undefined && { body }) });
      const kind = kindOf(operation, response.status);
      if (kind === undefined) throw new UnexpectedStatusError(response);
      answered.add(response);
      const json = kind === "json" || (kind === "negotiated" && JSON_TYPE.test(response.headers.get("Content-Type") ?? ""));
      const data = json ? await response.json() : kind === "none" ? undefined : await response.blob();
      return { ok: response.ok, status: response.status, data, response };
    };

    const isError = (error: unknown) => error instanceof ApiError && answered.has(error.response);
    return Object.assign(call, { isError }) as unknown as Endpoint<T>;
  }

  /** The endpoint of an operation, at its own route. The route's `{names}` must be the operation's path parameters. */
  function fromOperation<const Path extends string, T extends OperationTypes, const Candidate extends string = string>(operation: Routed<Path, T, Candidate>): Endpoint<T>;
  /** The endpoint at `path`, whose `{names}` must be the operation's path parameters. */
  function fromOperation<const Path extends string, T extends OperationTypes>(path: Path extends CheckedPath<Path, T> ? Path : CheckedPath<Path, T>, method: Method, operation: Operation<T>): Endpoint<T>;
  function fromOperation(...args: [operation: Operation] | [path: string, method: Method, operation: Operation]): Endpoint<OperationTypes> {
    if (args.length === 3) return endpoint(...args);
    const [operation] = args;
    if (operation.candidates) throw new TypeError(`Several routes fit the schema: ${operation.candidates.join(", ")}. Pass the path and method of one.`);
    if (!operation.route) throw new TypeError("The operation has no route. Write the routes with `bin/rails action_controller_openapi:routes`, or pass the path and method.");
    return endpoint(operation.route.path, operation.route.method, operation);
  }

  return { fromOperation };
}

/** The data of a 2xx response. For any other it throws an `ApiError`. */
export async function unwrap<R extends Reply<boolean, number, unknown>>(result: R | PromiseLike<R>): Promise<Extract<R, { ok: true }>["data"]> {
  const reply = await result;
  if (!reply.ok) throw new ApiError(reply as Reply<false, number, unknown>);
  return reply.data as Extract<R, { ok: true }>["data"];
}

function expand(path: string, params: Record<string, unknown>): string {
  return path.replace(/\{([^}]+)\}/g, (_, name: string) => {
    const value = params[name];
    if (value === undefined || value === null || value === "") throw new TypeError(`Missing path parameter "${name}" of ${path}`);
    return encodeURIComponent(String(value));
  });
}

function encode({ body }: Operation, value: unknown, headers: Headers): BodyInit {
  // `fetch` writes a form's content type itself, with a multipart body's boundary.
  if (body?.kind === "multipart") return formData(value as object);
  if (body?.kind === "urlencoded") return searchParams(value as object);
  headers.set("Content-Type", body?.contentType ?? "application/json");
  return body?.kind === "raw" ? (value as string | Blob) : JSON.stringify(value);
}

/** In the gem's order: the status, its class, then `default`. */
function kindOf({ responses }: Operation, status: number): ResponseKind | undefined {
  return responses[status] ?? responses[`${String(status)[0]}XX`] ?? responses.default;
}
