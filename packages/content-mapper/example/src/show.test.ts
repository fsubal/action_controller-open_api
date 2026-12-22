import { expect, test } from "vitest";
import expected from "../expected.json" with { type: "json" };
import operation from "../app/views/users/_show.schema.yaml";

test("the file loads under Vitest", () => {
  expect(operation).toEqual(expected);
});
