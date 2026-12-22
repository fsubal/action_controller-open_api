import type { NextConfig } from "next";
import withMapper from "action-controller-open-api/next";

const nextConfig: NextConfig = {
  // The example's operation file sits beside this app, under the example's own lockfile.
  turbopack: { root: import.meta.dirname + "/.." },
};

export default withMapper(nextConfig);
