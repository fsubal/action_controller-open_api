// The client against a stand-in `fetch`. Its types are checked by example/src/types.ts.
import assert from "node:assert/strict";
import { test } from "node:test";
import { ApiError, createClient, UnexpectedStatusError, unwrap, type Operation, type Result } from "../src/client/index.ts";

type Types = { path: { id: number }; query: { ids?: number[]; filter?: object; q?: string | null }; header: { "X-Tenant"?: string }; body?: object; responses: { 200: { name: string }; 404: { message: string }; default: undefined } };

const operation: Operation<Types> = {
  parameters: [{ name: "id", in: "path" }, { name: "X-Tenant", in: "header" }],
  body: { contentType: "application/json", kind: "json" },
  responses: { 200: "json", 404: "json", "5XX": "none", 503: "blob" },
};

function setup(answer: () => Response, override: Partial<Operation> = {}) {
  const requests: Request[] = [];
  const client = createClient({
    baseUrl: "https://api.test",
    headers: () => ({ "X-CSRF-Token": "t" }),
    fetch: async (url, init) => (requests.push(new Request(url as string, init)), answer()),
  });
  return { requests, show: client.fromOperation("/users/{id}", "POST", { ...operation, ...override } as Operation<Types>) };
}
const ok = () => Response.json({ name: "a" });

test("the request: path, Rails-style query, headers and JSON body", async () => {
  const { show, requests } = setup(ok);
  await show({ path: { id: 2 }, query: { ids: [1, 2], filter: { name: "a b", tags: ["x"] }, q: null }, header: { "X-Tenant": "acme" }, body: { name: "a" } }, { headers: { "X-Extra": "1" } });
  const [request] = requests;
  assert.equal(decodeURIComponent(request!.url), "https://api.test/users/2?ids[]=1&ids[]=2&filter[name]=a+b&filter[tags][]=x");
  assert.equal(request!.method, "POST");
  assert.deepEqual(await request!.json(), { name: "a" });
  const headers = Object.fromEntries(request!.headers);
  assert.deepEqual(headers, { accept: "application/json", "content-type": "application/json", "x-csrf-token": "t", "x-extra": "1", "x-tenant": "acme" });
});

test("a path parameter is escaped, and an empty one refused", async () => {
  const { show, requests } = setup(ok);
  await show({ path: { id: "a/b" as unknown as number } });
  assert.equal(requests[0]!.url, "https://api.test/users/a%2Fb");
  await assert.rejects(show({ path: {} as { id: number } }), /Missing path parameter "id"/);
});

test("form bodies are written as Rails reads them", async () => {
  const body = { name: "a", tags: ["x", "y"], profile: { file: new Blob(["hi"]) } };
  const multipart = setup(ok, { body: { contentType: "multipart/form-data", kind: "multipart" } });
  await multipart.show({ path: { id: 1 }, body });
  const form = await multipart.requests[0]!.formData();
  assert.deepEqual([...form.keys()], ["name", "tags[]", "tags[]", "profile[file]"]);
  assert.equal(await (form.get("profile[file]") as File).text(), "hi");

  const urlencoded = setup(ok, { body: { contentType: "application/x-www-form-urlencoded", kind: "urlencoded" } });
  await urlencoded.show({ path: { id: 1 }, body: { tags: ["x"] } });
  assert.equal(await urlencoded.requests[0]!.text(), "tags%5B%5D=x");
});

test("declared responses resolve, by status, then class", async () => {
  const get = (answer: () => Response) => setup(answer).show({ path: { id: 1 } }) as Promise<Result<Types> | { ok: boolean; status: number; data: unknown }>;
  const pick = ({ ok, status, data }: { ok: boolean; status: number; data: unknown }) => ({ ok, status, data });
  assert.deepEqual(pick(await get(ok)), { ok: true, status: 200, data: { name: "a" } });
  assert.deepEqual(pick(await get(() => Response.json({ message: "no" }, { status: 404 }))), { ok: false, status: 404, data: { message: "no" } });
  assert.deepEqual(pick(await get(() => new Response("x", { status: 500 }))), { ok: false, status: 500, data: undefined });
  assert.ok((await get(() => new Response("x", { status: 503 }))).data instanceof Blob);
});

test("a negotiated response is read by its content type", async () => {
  const get = (answer: () => Response) => setup(answer, { responses: { 200: "negotiated" } });
  const json = get(() => new Response('{"name":"a"}', { headers: { "Content-Type": "application/json; charset=utf-8" } }));
  assert.deepEqual((await json.show({ path: { id: 1 } })).data, { name: "a" });
  assert.equal(json.requests[0]!.headers.get("Accept"), "application/json");
  const csv = get(() => new Response("a,b", { headers: { "Content-Type": "text/csv" } }));
  const { data } = await csv.show({ path: { id: 1 } }, { headers: { Accept: "text/csv" } });
  assert.equal(await (data as unknown as Blob).text(), "a,b");
  assert.equal(csv.requests[0]!.headers.get("Accept"), "text/csv");
});

test("an undeclared status rejects, with its body unread", async () => {
  const error = await setup(() => new Response("teapot", { status: 418 })).show({ path: { id: 1 } }).then(() => undefined, (e: unknown) => e);
  assert.ok(error instanceof UnexpectedStatusError);
  assert.equal(await error.response.text(), "teapot");
});

test("a network failure rejects as fetch does", async () => {
  await assert.rejects(setup(() => { throw new TypeError("fetch failed"); }).show({ path: { id: 1 } }), { name: "TypeError", message: "fetch failed" });
});

test("unwrap gives the data or throws, and isError knows its own endpoint's errors", async () => {
  assert.deepEqual(await unwrap(setup(ok).show({ path: { id: 1 } })), { name: "a" });
  const { show } = setup(() => Response.json({ message: "no" }, { status: 404 }));
  const error = await unwrap(show({ path: { id: 1 } })).then(() => undefined, (e: unknown) => e);
  assert.ok(error instanceof ApiError);
  assert.ok(show.isError(error));
  assert.equal(error.status, 404);
  assert.equal(setup(ok).show.isError(error), false);
  assert.equal(show.isError(new Error("other")), false);
});

test("an operation with a route needs no path or method, and one without is refused", async () => {
  const requests: Request[] = [];
  const { fromOperation } = createClient({ baseUrl: "https://api.test", fetch: async (url, init) => (requests.push(new Request(url as string, init)), ok()) });
  const routed = { ...operation, route: { path: "/users/{id}", method: "PATCH" } } as const;
  await fromOperation(routed)({ path: { id: 2 } });
  await fromOperation("/v2/users/{id}", "PUT", routed)({ path: { id: 2 } });
  assert.deepEqual(requests.map(({ method, url }) => `${method} ${url}`), ["PATCH https://api.test/users/2", "PUT https://api.test/v2/users/2"]);
  // @ts-expect-error It has no route.
  assert.throws(() => fromOperation(operation), /action_controller_openapi:routes/);
  const several = { ...operation, candidates: ["PATCH /users/{id}", "PATCH /v2/users/{id}"] } as const;
  // @ts-expect-error Which one is not known.
  assert.throws(() => fromOperation(several), /Several routes fit the schema: PATCH \/users\/\{id\}, PATCH \/v2\/users\/\{id\}\. Pass/);
  fromOperation("/v2/users/{id}", "PATCH", several);
});
