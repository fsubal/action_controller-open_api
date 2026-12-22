import contentMapper from "action-controller-open-api/esbuild";

const result = await Bun.build({ entrypoints: ["src/main.ts"], outdir: "dist/bun", target: "node", plugins: [contentMapper()] });
if (!result.success) throw new AggregateError(result.logs, "Bun.build failed");
