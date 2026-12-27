import { AxeBuilder } from "@axe-core/playwright";
import { type Request, expect, test as base } from "@playwright/test";

type Answer = { status?: number; body?: unknown; lost?: boolean };
type Api = {
  // Answers a path such as "/approvals" or "/rpc/review". The last answer repeats.
  answer: (path: string, ...answers: Answer[]) => void;
  requests: Request[];
};

// Every test that imports from here also fails on an accessibility violation, a
// script error, a request nobody answered, or a page wider than the screen.
export const test = base.extend<{ live: boolean; problems: string[]; api: Api; quality: undefined }>({
  live: [false, { option: true }],
  problems: async ({}, use) => {
    await use([]);
  },
  api: [async ({ page, live, problems }, use) => {
    const answers = new Map<string, Answer[]>();
    const requests: Request[] = [];
    if (!live) {
      await page.route("http://api.invalid/**", async (route) => {
        const { pathname } = new URL(route.request().url());
        requests.push(route.request());
        const queue = answers.get(pathname);
        const answer = queue && queue.length > 1 ? queue.shift() : queue?.[0];
        if (!answer) problems.push(`No answer for ${pathname}. Add one with api.answer()`);
        if (!answer || answer.lost) return route.abort();
        return route.fulfill({ status: answer.status ?? 200, json: answer.body ?? {}, headers: { "Access-Control-Allow-Origin": "*" } });
      });
    }
    await use({ answer: (path, ...list) => void answers.set(path, list), requests });
  }, { auto: true }],
  quality: [
    async ({ page, problems }, use, info) => {
      page.on("pageerror", (error) => problems.push(error.message));
      page.on("console", (message) => {
        // Browsers log every refused request. The test itself checks those.
        if (message.type() === "error" && !message.text().startsWith("Failed to load resource")) problems.push(message.text());
      });
      await use(undefined);
      if (info.status !== info.expectedStatus) return;
      const { violations } = await new AxeBuilder({ page }).withTags(["wcag2a", "wcag2aa", "wcag21a", "wcag21aa", "wcag22aa"]).analyze();
      for (const { id, help, nodes } of violations) problems.push(`${id}: ${help} at ${nodes.map((node) => node.target.join(" ")).join(", ")}`);
      const overflow = await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth);
      if (overflow > 0) problems.push(`The page is ${overflow}px wider than the screen`);
      expect(problems).toEqual([]);
    },
    { auto: true },
  ],
});

export { expect };
