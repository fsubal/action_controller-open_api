import usersShow from "../app/views/users/_show.schema.yaml";

// The module's value, held to its type exactly. The schema itself is not in it.
usersShow.parameters[0].name satisfies "id";
usersShow.responses["404"] satisfies "json";
// @ts-expect-error The value is what a request needs, not the schema.
usersShow.summary;

console.log(JSON.stringify(usersShow));
