import { defineConfig, type Plugin } from "vite";

// Without this a production build would quietly call the local API.
const requireApiUrl: Plugin = {
  name: "require-api-url",
  apply: "build",
  configResolved({ env }) {
    if (!env["VITE_API_URL"]) throw new Error("Set VITE_API_URL to the public address of the API");
  },
};

export default defineConfig({ plugins: [requireApiUrl], build: { target: "es2022" } });
