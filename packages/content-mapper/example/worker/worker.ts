import operation from "../app/views/users/_show.schema.yaml";

export default {
  fetch() {
    return Response.json(operation);
  },
};
