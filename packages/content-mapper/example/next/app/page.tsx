import operation from "../../app/views/users/_show.schema.yaml";
import { Client } from "./client";

export default function Page() {
  return (
    <main>
      <pre id="server">{JSON.stringify(operation)}</pre>
      <Client />
    </main>
  );
}
