import { expect, test } from "vitest";
import expected from "../expected.json" with { type: "json" };
import { createClient } from "action-controller-open-api/client";
import { examples as users } from "../app/views/users/_user.schema.yaml";
import operation, { examples } from "../app/views/users/show.schema.yaml";

test("the file loads under Vitest", () => {
  expect(operation).toEqual(expected);
});

test("the examples stand in for the server", async () => {
  const { fromOperation } = createClient({ baseUrl: "http://test", fetch: async () => Response.json(examples.responses[200].admin) });
  const res = await fromOperation(operation)({ path: { id: 1 } });
  expect(res.data).toEqual(users[0]);
  expect(examples.responses[404].default.message).toBe("Not found");
});
