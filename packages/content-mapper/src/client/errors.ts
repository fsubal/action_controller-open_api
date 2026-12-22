import type { Reply } from "./types.ts";

/** A declared response other than 2xx, thrown by `unwrap`. An endpoint's `isError` gives it its types. */
export class ApiError<Status extends number = number, Data = unknown> extends Error {
  override readonly name = "ApiError";
  readonly status: Status;
  readonly data: Data;
  readonly response: Response;

  constructor(reply: Reply<false, Status, Data>) {
    super(`${reply.response.url || "The request"} answered ${reply.status}`);
    this.status = reply.status;
    this.data = reply.data;
    this.response = reply.response;
  }
}

/** A response whose status the schema doesn't declare. Its body is unread. */
export class UnexpectedStatusError extends Error {
  override readonly name = "UnexpectedStatusError";
  readonly status: number;
  readonly response: Response;

  constructor(response: Response) {
    super(`${response.url || "The request"} answered ${response.status}, which its schema does not declare`);
    this.status = response.status;
    this.response = response;
  }
}

/** The `ApiError` of each member of a `Result` that isn't 2xx. */
export type ErrorOf<R> = R extends Reply<false, infer Status, infer Data> ? ApiError<Status, Data> : never;
