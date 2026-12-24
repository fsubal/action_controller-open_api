import operation from "../app/views/users/show.schema.yaml";

export default {
  fetch() {
    return Response.json(operation);
  },
};
