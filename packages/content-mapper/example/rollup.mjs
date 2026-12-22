import { rollup } from "rollup";
import contentMapper from "action-controller-open-api/vite";

const bundle = await rollup({ input: "src/print.js", plugins: [contentMapper()] });
await bundle.write({ file: "dist/rollup.mjs", format: "es" });
