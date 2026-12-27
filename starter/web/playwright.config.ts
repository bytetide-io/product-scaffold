import { defineConfig, devices } from "@playwright/test";

const port = 4179;
const apiUrl = process.env["VITE_API_URL"] ?? "http://api.invalid";
const executablePath = process.env["CHROMIUM_PATH"];
const desktop = devices["Desktop Chrome"];

// Tests run against the production build. Feature specs answer API requests
// themselves. The journey runs in make ci against the real database.
export default defineConfig({
  forbidOnly: true,
  retries: 0,
  reporter: "line",
  use: {
    baseURL: `http://localhost:${port}`,
    trace: "retain-on-failure",
    ...(executablePath ? { launchOptions: { executablePath } } : {}),
  },
  projects: [
    { name: "desktop", testDir: "src", use: { ...desktop } },
    { name: "phone", testDir: "src", use: { ...desktop, viewport: { width: 360, height: 740 } } },
    { name: "journey", testDir: "test", use: { ...desktop } },
  ],
  webServer: {
    command: `npx vite build --logLevel error && npx vite preview --port ${port} --strictPort`,
    env: { VITE_API_URL: apiUrl },
    port,
    reuseExistingServer: false,
    // Lets Vite release its lock before the next run starts.
    gracefulShutdown: { signal: "SIGTERM", timeout: 5000 },
  },
});
