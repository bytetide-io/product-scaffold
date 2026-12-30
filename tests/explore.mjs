// Run from a generated project with Docker. Opens make explore on a real database and
// follows the links a developer would. Pass the Compose project through the environment.
import assert from "node:assert/strict";
import { execFileSync, spawn } from "node:child_process";
import { rmSync, writeFileSync } from "node:fs";
import { get } from "node:http";
import { createRequire } from "node:module";
import path from "node:path";
import { once } from "node:events";
import { pathToFileURL } from "node:url";

const { link } = await import(pathToFileURL(path.resolve(".scaffold/explore/model.mjs")));

// Links read from function text ignore comments and longer names.
const fn = (name, definition, schema = "app") =>
  ({ id: `${schema}.${name}()`, qualified: `${schema}.${name}`, schema, name, definition, uses: [], callable_by: [] });
const small = link({
  relations: ["app.item", "app.item_log"].map((id) => ({ id, uses: [], triggers: [], columns: [] })),
  foreign_keys: [], charts: [],
  functions: [fn("a", "SELECT 1 FROM app.item_log -- app.item\n/* app.b() */"), fn("b", "SELECT app.a()")],
});
// Someone else's workflow.state is not a statechart.
link({ relations: [{ id: "app.item", uses: [], triggers: [], columns: [] }], functions: [], charts: [],
  foreign_keys: [{ from: "app.item", to: "workflow.state", columns: ["state_id"], references: ["id"] }] });
assert.deepEqual(small.uses.map((u) => `${u.from} ${u.to} ${u.source}`), ["app.a() app.item_log inferred", "app.b() app.a() inferred"]);

const json = execFileSync("make", ["-s", "explore-json"], { encoding: "utf8" });
const data = JSON.parse(json);
const chart = data.charts.find((c) => c.id === "approval@1.0.0");
assert.deepEqual(chart.tables, ["app.approval"]);
assert.deepEqual(chart.commands, ["api.review(p_id uuid, p_event text, p_request_key uuid)"]);
assert.deepEqual(data.functions.find((f) => f.id === chart.commands[0]).callable_by, ["app_member"]);
assert.ok(data.uses.some((u) => u.from === "api.my_approvals" && u.to === "app.approval" && u.source === "recorded"));
assert.deepEqual(data.relations.filter((r) => ["app", "api"].includes(r.schema) && !r.description).map((r) => r.id), []);
assert.doesNotMatch(json, /Review the project brief|Private approval fixture|must survive/, "Row contents must stay in the database");

// A chart that is not deployed yet, with substates, a step back and an event that changes nothing.
const draft = "charts/order-1.0.0.scxml";
writeFileSync(draft, `<scxml xmlns="http://www.w3.org/2005/07/scxml" version="1.0" name="order" initial="draft">
  <state id="draft"><transition event="edit" target="draft"/><transition event="submit" target="review"/></state>
  <state id="review" initial="checking">
    <transition event="reject" target="draft"/>
    <transition event="done.state.review" target="paid"/>
    <state id="checking"><transition event="pass" target="signing"/></state>
    <state id="signing"><transition event="return" target="checking"/><transition event="sign" target="signed"/></state>
    <final id="signed"/>
  </state>
  <final id="paid"/>
</scxml>`);
const parallel = "charts/contract-1.0.0.scxml";
writeFileSync(parallel, `<scxml xmlns="http://www.w3.org/2005/07/scxml" version="1.0" name="contract" initial="checks">
  <parallel id="checks">
    <transition event="done.state.checks" target="approved"/>
    <state id="legal" initial="legal_open">
      <state id="legal_open"><transition event="legal_pass" target="legal_done"/></state><final id="legal_done"/>
    </state>
    <state id="finance" initial="finance_open">
      <state id="finance_open"><transition event="finance_pass" target="finance_done"/></state><final id="finance_done"/>
    </state>
  </parallel>
  <final id="approved"/>
</scxml>`);
const port = 4471;
const server = spawn("make", ["-s", "explore"], { env: { ...process.env, EXPLORE_PORT: port }, detached: true, stdio: ["ignore", "pipe", "inherit"] });
let browser;
try {
  for await (const chunk of server.stdout) if (String(chunk).includes(`http://localhost:${port}`)) break;
  const status = (host, path = "/data.json") => new Promise((resolve, reject) =>
    get({ host: "127.0.0.1", port, path, headers: { host } }, (r) => { r.resume(); resolve(r.statusCode); }).on("error", reject));
  assert.equal(await status("attacker.example"), 403);
  assert.equal(await status(`localhost:${port}`, "//"), 404);

  const require = createRequire(path.resolve("web/package.json"));
  const { chromium } = require("@playwright/test");
  const { AxeBuilder } = require("@axe-core/playwright");
  browser = await chromium.launch(process.env.CHROMIUM_PATH ? { executablePath: process.env.CHROMIUM_PATH } : {});
  for (const viewport of [{ width: 1440, height: 900 }, { width: 360, height: 740 }]) {
    const context = await browser.newContext({ viewport });
    const page = await context.newPage();
    const problems = [];
    page.on("console", (m) => { if (["error", "warning"].includes(m.type())) problems.push(m.text()); });
    page.on("pageerror", (e) => problems.push(e.message));
    const accessible = async () => assert.deepEqual((await new AxeBuilder({ page }).analyze()).violations.map((v) => `${v.id}: ${v.nodes[0].html}`), []);
    await page.goto(`http://localhost:${port}`);
    const diagram = page.getByRole("region", { name: "Diagram" });
    const details = page.getByRole("region", { name: "Details" });
    await diagram.getByRole("link", { name: /^app\.approval id/ }).click();
    await details.getByText("Something a reviewer must decide on").waitFor();
    await accessible();
    // Drawing the page again keeps the keyboard where it was, and a schema can be hidden while its table is open.
    const focused = () => page.evaluate(() => document.activeElement.getAttribute("href") ?? document.activeElement.value ?? document.activeElement.id);
    assert.equal(await focused(), "#/relation/app.approval");
    await page.getByRole("checkbox", { name: "app", exact: true }).press("Space");
    await diagram.getByRole("link", { name: /^app\.approval id/ }).waitFor({ state: "detached" });
    assert.equal(await focused(), "app");
    await page.getByRole("checkbox", { name: "app", exact: true }).press("Space");
    await details.getByRole("link", { name: "approval 1.0.0" }).click();
    await diagram.getByRole("link", { name: /^pending start \d+ now/ }).waitFor();
    await diagram.getByRole("link", { name: /^pending/ }).click();
    await details.getByText("approve, then approved").waitFor();
    await accessible();
    await details.getByRole("link", { name: /^api\.review/ }).click();
    await details.getByRole("heading", { name: /^api\.review/ }).waitFor();
    assert.equal(await focused(), "details");
    await details.getByRole("link", { name: "app_member", exact: true }).click();
    await details.getByRole("heading", { name: "app_member" }).waitFor();
    await accessible();
    await page.getByLabel("Search").fill("approval_event");
    await page.getByRole("link", { name: "app.approval_event", exact: true }).click();
    await details.getByText("Inserting one moves the approval").waitFor();
    await page.goto(`http://localhost:${port}/#/chart/order%401.0.0`);
    await diagram.getByRole("link", { name: "draft start ↻ edit" }).waitFor();
    await details.getByText("not deployed", { exact: true }).waitFor();
    const box = (name) => diagram.getByRole("link", { name }).locator("rect").boundingBox();
    const outer = await box(/^review/);
    for (const name of [/^checking/, /^signing/, /^signed/]) {
      const inner = await box(name);
      assert.ok(inner.x > outer.x && inner.y > outer.y && inner.x + inner.width < outer.x + outer.width
        && inner.y + inner.height < outer.y + outer.height, `${name} is drawn inside review`);
    }
    await diagram.getByRole("link", { name: /^signing/ }).click();
    await details.getByText("reject, then draft (from review)").waitFor();
    await details.getByRole("link", { name: "review", exact: true }).first().click();
    await details.getByText("when finished, then paid").waitFor();
    await accessible();
    await page.goto(`http://localhost:${port}/#/chart/contract%401.0.0`);
    await diagram.getByRole("link", { name: /^checks all parts at once, start/ }).getByText("checks", { exact: true }).click();
    await details.getByText("All its parts are active at the same time.").waitFor();
    const [checks, legal, finance] = [await box(/^checks/), await box(/^legal(?!_)/), await box(/^finance(?!_)/)];
    for (const part of [legal, finance]) assert.ok(part.y > checks.y && part.y + part.height < checks.y + checks.height, "A part is drawn inside the parallel state");
    assert.ok(legal.y + legal.height < finance.y || finance.y + finance.height < legal.y, "Parts are drawn next to each other, not over each other");
    await accessible();
    if (process.env.EXPLORE_SHOT) await page.screenshot({ path: `${process.env.EXPLORE_SHOT}-${viewport.width}.png` });
    assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true, "The page is wider than the screen");
    assert.deepEqual(problems, []);
    await context.close();
  }
} finally {
  rmSync(draft);
  rmSync(parallel);
  await browser?.close();
  const stopped = once(server, "exit");
  process.kill(-server.pid, "SIGINT");
  await stopped;
}
console.log("The explorer shows the deployed database and statecharts");
