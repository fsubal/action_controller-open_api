// What a schema file's module and the client agree on, and the types the client derives from it.

export type ParameterDescriptor = { readonly name: string; readonly in: "path" | "query" | "header" };
export type BodyKind = "json" | "multipart" | "urlencoded" | "raw";
/**
 * How `data` is read. `negotiated` is for a status with both JSON and other content, where the
 * response's own content type decides. With `none` the body is left unread in `response`.
 */
export type ResponseKind = "json" | "blob" | "negotiated" | "none";

export type Method = "GET" | "POST" | "PUT" | "PATCH" | "DELETE";
export type Route = { readonly path: string; readonly method: Method };

/** The value a schema file's module exports by default. */
export type OperationDescriptor = {
  /** From the routes file, where it has one for the schema file. */
  readonly route?: Route;
  /** Instead of `route`, where the routes file has several that fit the schema: each as `GET /users`. */
  readonly candidates?: readonly string[];
  readonly parameters: readonly ParameterDescriptor[];
  readonly body: { readonly contentType: string; readonly kind: BodyKind } | null;
  /** By status: `"200"`, `"4XX"` or `"default"`. */
  readonly responses: { readonly [status: string]: ResponseKind };
};

export type OperationTypes = { path: object; query: object; header: object; body?: unknown; responses: object };

/** That value with its types, which exist only for TypeScript. */
export type Operation<T extends OperationTypes = OperationTypes> = OperationDescriptor & { readonly "~types"?: T };

// ---- The path ----

type PathNames<Path extends string> = Path extends `${string}{${infer Name}}${infer Rest}` ? Name | PathNames<Rest> : never;

/** `Path` itself where its `{names}` are the operation's path parameters, else what is wrong. */
export type CheckedPath<Path extends string, T extends OperationTypes> = [Exclude<PathNames<Path>, keyof T["path"]>] extends [never]
  ? [Exclude<keyof T["path"], PathNames<Path>>] extends [never]
    ? Path
    : `The path lacks {${Exclude<keyof T["path"], PathNames<Path>> & string}}, a path parameter of the schema`
  : `The schema has no path parameter "${Exclude<PathNames<Path>, keyof T["path"]>}"`;

/**
 * An operation whose route is known: `bin/rails action_controller_openapi:routes` writes it.
 * `Candidate` is `string` where the operation's type names no candidates.
 */
export type Routed<Path extends string, T extends OperationTypes, Candidate extends string> = Operation<T> & { readonly candidates?: readonly Candidate[] } & (string extends Candidate
    ? { readonly route: { readonly path: Path extends CheckedPath<Path, T> ? Path : CheckedPath<Path, T> } }
    : { readonly candidates: "Several routes fit the schema: pass the path and method of one" });

// ---- The arguments ----

type Part<Name extends string, Value> = [keyof Value] extends [never] ? {} : {} extends Value ? { [K in Name]?: Value } : { [K in Name]: Value };
type BodyPart<T> = "body" extends keyof T ? Pick<T, "body"> : {};
type Flat<T> = { [K in keyof T]: T[K] };

export type RequestArgs<T extends OperationTypes> = Flat<Part<"path", T["path"]> & Part<"query", T["query"]> & Part<"header", T["header"]> & BodyPart<T>>;

/** What `fetch` takes beyond what the operation decides. */
export type RequestOptions = Omit<RequestInit, "method" | "body">;

export type CallArgs<T extends OperationTypes> = {} extends RequestArgs<T> ? [args?: RequestArgs<T>, options?: RequestOptions] : [args: RequestArgs<T>, options?: RequestOptions];

// ---- The result ----

type Success = 200 | 201 | 202 | 203 | 204 | 205 | 206 | 207 | 208 | 226;
type Failure =
  | 300 | 301 | 302 | 303 | 304 | 305 | 307 | 308
  | 400 | 401 | 402 | 403 | 404 | 405 | 406 | 407 | 408 | 409 | 410 | 411 | 412 | 413 | 414 | 415 | 416 | 417 | 418
  | 421 | 422 | 423 | 424 | 425 | 426 | 428 | 429 | 431 | 451
  | 500 | 501 | 502 | 503 | 504 | 505 | 506 | 507 | 508 | 510 | 511;
type HttpStatus = Success | Failure;

type InClass<Key, Status = HttpStatus> = Key extends `${infer Digit}XX` ? (Status extends number ? (`${Status}` extends `${Digit}${string}` ? Status : never) : never) : never;

/**
 * The statuses a key of `responses` stands for. `4XX` and `default` are written out as the statuses
 * no more specific key has: were they `number`, `status === 404` would narrow nothing.
 */
type StatusesOf<Key, Responses> = Key extends number
  ? Key
  : Key extends "default"
    ? Exclude<HttpStatus, keyof Responses | InClass<keyof Responses>>
    : Exclude<InClass<Key>, keyof Responses>;

type IsSuccess<Status extends number> = `${Status}` extends `2${string}` ? true : false;
type SuccessOf<Status> = Status extends number ? (IsSuccess<Status> extends true ? Status : never) : never;

export type Reply<Ok extends boolean, Status extends number, Data> = { readonly ok: Ok; readonly status: Status; readonly data: Data; readonly response: Response };
type ReplyOrNever<Ok extends boolean, Status extends number, Data> = [Status] extends [never] ? never : Reply<Ok, Status, Data>;

/** A union with a member for each response the schema declares, told apart by `status` or `ok`. */
export type Result<T extends OperationTypes> = {
  [Key in keyof T["responses"]]:
    | ReplyOrNever<true, SuccessOf<StatusesOf<Key, T["responses"]>>, T["responses"][Key]>
    | ReplyOrNever<false, Exclude<StatusesOf<Key, T["responses"]>, SuccessOf<StatusesOf<Key, T["responses"]>>>, T["responses"][Key]>;
}[keyof T["responses"]];
