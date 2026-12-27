import { expect, test } from "../../../test/fixtures";

const pending = { id: "1", title: "Buy a ladder", state: "pending", events: ["approve"] };
const approved = { ...pending, state: "approved", events: [] };
const signedIn = "/#token=sample";

test.beforeEach(({ api }) => {
  api.answer("/approvals", { body: [] });
});

test("shows the public list and how to sign in", async ({ page, api }) => {
  api.answer("/approvals", { body: [approved] });
  await page.goto("/");
  await expect(page.getByRole("listitem")).toContainText("Buy a ladder");
  await expect(page.getByText("Sign in to review")).toBeVisible();
});

test("says when there is nothing to show", async ({ page }) => {
  await page.goto("/");
  await expect(page.getByText("No approvals yet.")).toBeVisible();
});

test("says when the list cannot load", async ({ page, api }) => {
  api.answer("/approvals", { status: 400 });
  await page.goto("/");
  await expect(page.getByRole("alert")).toHaveText("Could not load approvals.");
});

test("refuses a response that does not match the contract", async ({ page, api }) => {
  api.answer("/approvals", { body: [{ id: "1" }] });
  await page.goto("/");
  await expect(page.getByText("Loading approvals…")).toBeVisible();
  await expect(page.getByRole("alert")).toHaveText("Could not load approvals.", { timeout: 15_000 });
});

test("offers only the events the database allows", async ({ page, api }) => {
  api.answer("/my_approvals", { body: [pending, { ...approved, id: "2" }] });
  await page.goto(signedIn);
  await expect(page.getByRole("button", { name: "Approve" })).toHaveCount(1);
});

test("retries a lost command with the same request key", async ({ page, api }) => {
  api.answer("/my_approvals", { body: [pending] }, { body: [approved] });
  api.answer("/rpc/review", { lost: true }, { body: "approved" });
  await page.goto(signedIn);
  await page.getByRole("button", { name: "Approve" }).click();
  await expect(page.getByRole("listitem")).toContainText("Approved");
  const commands = api.requests.filter((request) => request.method() === "POST").map((request) => request.postData());
  expect(commands).toHaveLength(2);
  expect(commands[0]).toBe(commands[1]);
});

test("explains a refused command", async ({ page, api }) => {
  api.answer("/my_approvals", { body: [pending] });
  api.answer("/rpc/review", { status: 409 });
  await page.goto(signedIn);
  await page.getByRole("button", { name: "Approve" }).click();
  await expect(page.getByRole("alert")).toContainText("The approval was not changed.");
});

test("does not claim that a lost command failed", async ({ page, api }) => {
  api.answer("/my_approvals", { body: [pending] });
  api.answer("/rpc/review", { lost: true });
  await page.goto(signedIn);
  await page.getByRole("button", { name: "Approve" }).click();
  await expect(page.getByRole("alert")).toContainText("We could not confirm the change.", { timeout: 15_000 });
});

test("asks for a new sign in when the session has expired", async ({ page, api }) => {
  api.answer("/my_approvals", { status: 401 });
  await page.goto(signedIn);
  await expect(page.getByRole("alert")).toHaveText("Your session has expired. Sign in again.");
  await page.getByRole("button", { name: "Sign out" }).click();
  await expect(page.getByText("Sign in to review")).toBeVisible();
});
