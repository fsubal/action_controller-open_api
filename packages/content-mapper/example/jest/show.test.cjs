const expected = require("../expected.json");
const operation = require("../app/views/users/_show.schema.yaml").default;

test("the file loads under Jest", () => {
  expect(operation).toEqual(expected);
});
