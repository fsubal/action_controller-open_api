"use client";
import operation from "../../app/views/users/_show.schema.yaml";

// A client component, so the file is bundled for the browser too.
export function Client() {
  return <pre id="client">{JSON.stringify(operation)}</pre>;
}
