// Parameters as Rails reads them: `ids[]=1&ids[]=2` and `filter[name]=a`. Given OpenAPI's default,
// `ids=1&ids=2`, Rails would keep the last value alone.

/** Each scalar in `value` with its Rails parameter name. `null` and `undefined` are left out. */
export function* entries(value: object): Generator<[name: string, value: string | Blob]> {
  for (const [name, child] of Object.entries(value)) yield* nested(name, child);
}

function* nested(name: string, value: unknown): Generator<[string, string | Blob]> {
  if (value === null || value === undefined) return;
  if (Array.isArray(value)) for (const item of value) yield* nested(`${name}[]`, item);
  else if (value instanceof Blob) yield [name, value];
  else if (typeof value === "object") for (const [key, child] of Object.entries(value)) yield* nested(`${name}[${key}]`, child);
  else yield [name, String(value)];
}

export function searchParams(value: object): URLSearchParams {
  const params = new URLSearchParams();
  for (const [name, entry] of entries(value)) if (typeof entry === "string") params.append(name, entry);
  return params;
}

export function formData(value: object): FormData {
  const form = new FormData();
  for (const [name, entry] of entries(value)) form.append(name, entry);
  return form;
}
