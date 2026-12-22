import { fileURLToPath } from "node:url";

export default {
  mode: "production",
  target: "node",
  entry: "./src/print.js",
  output: { path: fileURLToPath(new URL("dist/webpack", import.meta.url)), filename: "main.cjs" },
  module: { rules: [{ test: /\.schema\.(ya?ml|jsonc)$/, use: "action-controller-open-api/webpack" }] },
};
