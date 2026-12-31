// Calls the gem's dummy Rails app (test/dummy) through its own schema files. test/dummy.test.ts
// starts the app and runs this with the
// app's address. The paths and methods are from the app's config/openapi_routes.json.
import assert from "node:assert/strict";
import { createClient, unwrap } from "action-controller-open-api/client";
import itemsCreate from "../../../../test/dummy/app/views/items/create.schema.jsonc";
import itemsShow from "../../../../test/dummy/app/views/items/show.schema.yaml";

const { fromOperation } = createClient({ baseUrl: process.argv[2] });
const getItem = fromOperation(itemsShow);
const createItem = fromOperation(itemsCreate);

const found = await getItem({ path: { id: 2 } });
assert.ok(found.ok);
assert.equal(found.data.name satisfies string, "Item 2");

const missing = await getItem({ path: { id: 999 } });
assert.ok(missing.status === 404);
assert.equal(missing.data.error satisfies string, "Not found");

const created = await unwrap(createItem({ body: { name: "New" } }));
assert.equal(created.name satisfies string, "New");

// The 400 is declared for all operations, in app/views/_responses.schema.yaml.
const invalid = await createItem({ body: { name: 1 as unknown as string } });
assert.ok(invalid.status === 400);
assert.equal(invalid.data.errors[0]?.pointer satisfies string | undefined, "/name");

try {
  await unwrap(getItem({ path: { id: 999 } }));
  assert.fail("unwrap must throw");
} catch (error) {
  assert.ok(getItem.isError(error));
  assert.ok(error.status === 404);
  assert.equal(error.data.error satisfies string, "Not found");
  assert.equal(createItem.isError(error), false);
}

console.log("ok");
