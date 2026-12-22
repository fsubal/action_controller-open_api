import { cloudflare } from "@cloudflare/vite-plugin";
import { defineConfig } from "vite";
import contentMapper from "action-controller-open-api/vite";

export default defineConfig({ plugins: [contentMapper(), cloudflare({ inspectorPort: false })] }); // The tests run two at once, which would share the port.
