import { expect, test } from "./fixtures";

test.use({ live: true });

// Runs in make ci with a real session from make dev-session.
test("a reviewer approves an assigned request", async ({ page }) => {
  await page.goto(process.env["SESSION_HASH"] ?? "");
  const mine = page.getByRole("region", { name: "Assigned to you" });
  await mine.getByRole("button", { name: "Approve" }).click();
  await expect(mine.getByRole("listitem")).toContainText("Approved");
  await expect(mine.getByRole("button", { name: "Approve" })).toHaveCount(0);
  await page.reload();
  await expect(mine.getByRole("listitem")).toContainText("Approved");
});
