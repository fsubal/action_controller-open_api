// The types of the client, checked by tsc alone: each `@ts-expect-error` fails if its line is valid.
import { ApiError, createClient, unwrap } from "action-controller-open-api/client";
import { examples as users, type Schema as User, type Schemas as UserSchemas } from "../app/views/users/_user.schema.yaml";
import usersCreate from "../app/views/users/create.schema.jsonc";
import usersIndex, { type Query } from "../app/views/users/index.schema.yml";
import usersShow, { examples, type Responses, type Schemas } from "../app/views/users/show.schema.yaml";

type Equal<A, B> = (<T>() => T extends A ? 1 : 2) extends <T>() => T extends B ? 1 : 2 ? true : false;
const equal = <A, B>(_: Equal<A, B>): void => {};

const { fromOperation } = createClient();
const show = fromOperation("/users/{id}", "GET", usersShow);
const index = fromOperation("/users", "GET", usersIndex);
const create = fromOperation("/users", "POST", usersCreate);

// The path's names must be the schema's path parameters.
// @ts-expect-error A misspelled parameter.
fromOperation("/users/{user_id}", "GET", usersShow);
// @ts-expect-error A missing parameter.
fromOperation("/users", "GET", usersShow);
// @ts-expect-error A parameter the schema doesn't have.
fromOperation("/users/{id}", "GET", usersIndex);
// @ts-expect-error Not a method.
fromOperation("/users/{id}", "FETCH", usersShow);

// With the routes file (config/openapi_routes.json), the operation alone will do.
const routed = fromOperation(usersShow);
equal<typeof routed, typeof show>(true);
usersShow.route.path satisfies "/users/{id}";
// @ts-expect-error The routes file lacks this one.
fromOperation(usersIndex);
// @ts-expect-error A route whose parameter the schema doesn't have, as after a rename.
fromOperation({ ...usersShow, route: { path: "/users/{user_id}", method: "GET" } });

// An example has the type of its schema.
equal<(typeof examples.responses)[200]["admin"], User>(true);
equal<(typeof examples.responses)[404]["default"], Schemas["Error"]>(true);
equal<(typeof users)[0], User>(true);
// @ts-expect-error An example the file doesn't have.
examples.responses[200].guest;

export async function checks(error: unknown) {
  equal<Responses[200], User>(true);
  // A partial's type is the same one from the partial and through an operation.
  equal<User["role"], UserSchemas["Role"]>(true);
  equal<User["role"], "admin" | "member">(true);
  equal<User["manager"], User | null>(true);
  equal<Query["roles"], ("admin" | "member")[] | undefined>(true);

  const res = await show({ path: { id: 2 } }, { signal: AbortSignal.timeout(1000) });
  equal<typeof res.status, 200 | 404>(true);
  if (res.ok) equal<typeof res.data, User>(true);
  else equal<typeof res.data, Schemas["Error"]>(true);
  if (res.status === 404) equal<typeof res.data, Schemas["Error"]>(true);
  // @ts-expect-error A status the schema doesn't declare.
  if (res.status === 500) return;

  // @ts-expect-error The path parameters are required.
  await show();
  // @ts-expect-error `id` is a number.
  await show({ path: { id: "2" } });
  // @ts-expect-error The schema has no query.
  await show({ path: { id: 2 }, query: { page: 1 } });

  // Every argument of `index` is optional. `4XX` and `default` narrow by status too.
  const list = await index();
  await index({ query: { roles: ["admin"], filter: { name: "a" } }, header: { "X-Tenant": "t" } });
  if (list.status === 200) equal<typeof list.data, { id: number }[]>(true);
  if (list.status === 422) equal<typeof list.data, { message: string }>(true);
  if (list.status === 500) equal<typeof list.data, undefined>(true);

  const created = await create({ body: { name: "a", avatar: new Blob() } });
  equal<typeof created.status, 201 | 204>(true);
  // @ts-expect-error The body is required.
  await create();

  equal<Awaited<ReturnType<typeof unwrap<typeof res>>>, User>(true);
  const user = await unwrap(show({ path: { id: 2 } }));
  equal<typeof user, User>(true);
  if (show.isError(error)) {
    equal<typeof error, ApiError<404, Schemas["Error"]>>(true);
  }
  if (index.isError(error) && error.status === 404) equal<typeof error.data, { message: string }>(true);
}
