// Run from a freshly generated starter. Breaks each frontend rule once and
// expects the shared checks to notice. Restores every file it touches.
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import path from "node:path";

process.chdir("web");
const run = (command, ...args) => {
  const { status, stdout, stderr } = spawnSync(command, args, { encoding: "utf8" });
  return { status, output: stdout + stderr };
};
const lint = (...args) => run("node_modules/.bin/eslint", "--config", "../.scaffold/web/eslint.config.mjs", ...args);
const check = () => run("node", "../.scaffold/web/check.mjs");

function withFiles(files, test) {
  const before = Object.keys(files).map((file) => [file, existsSync(file) ? readFileSync(file) : null]);
  try {
    for (const [file, text] of Object.entries(files)) {
      mkdirSync(path.dirname(file), { recursive: true });
      writeFileSync(file, text);
    }
    return test();
  } finally {
    for (const [file, text] of before) text === null ? rmSync(file) : writeFileSync(file, text);
    rmSync("src/features/other", { recursive: true, force: true });
  }
}

// [file, code, the rule that must fail]. The files are linted in one run.
const feature = "src/features/approvals/";
const syntax = "no-restricted-syntax";
const broken = [
  [feature + "p01.ts", 'export const load = () => fetch("/x");', "no-restricted-globals"],
  [feature + "p02.ts", 'export const load = () => window.fetch("/x");', "no-restricted-properties"],
  [feature + "p03.ts", 'export const read = () => localStorage.getItem("x");', "no-restricted-globals"],
  [feature + "p04.ts", 'import { send } from "../../shared/api/client";\nexport const go = send;', "scaffold/imports"],
  [feature + "p05.ts", 'import { App } from "../../app/app";\nexport const Page = App;', "scaffold/imports"],
  [feature + "p06.ts", 'import { other } from "../other/other";\nexport const mine = other;', "scaffold/imports"],
  ["src/features/other/other.ts", 'export const other = "x";\nexport const load = () => import("../approvals/strings");', "scaffold/imports"],
  ["src/shared/p07.ts", 'import { en } from "../features/approvals/strings";\nexport const text = en;', "scaffold/imports"],
  [feature + "p08.ts", 'import { chromium } from "playwright-core";\nexport const browser = chromium;', "scaffold/imports"],
  [feature + "p09.ts", 'export const open = (row: { state: string }) => row.state === "pending";', "scaffold/server-decides"],
  [feature + "p10.ts", 'export const open = (row: { state: string }) => ["pending"].includes(row.state);', "scaffold/server-decides"],
  [feature + "p11.ts", "export const options = { mutationFn: () => Promise.resolve(crypto.randomUUID()) };", "scaffold/stable-request-key"],
  [feature + "p12.tsx", "export const Title = () => <h2>Approvals</h2>;", "scaffold/translated-text"],
  [feature + "p13.tsx", 'export const Logo = ({ on }: { on: boolean }) => <img src="/x.svg" alt={on ? "On" : ""} />;', "scaffold/translated-text"],
  [feature + "Wrong_Name.ts", "export const one = 1;", "scaffold/file-names"],
  [feature + "index.ts", 'export { en } from "./strings";', "scaffold/file-names"],
  ["src/helpers.ts", "export const one = 1;", "scaffold/file-names"],
  [feature + "p14.ts", 'export * from "./strings";', syntax],
  [feature + "p15.ts", "export default 1;", syntax],
  [feature + "p16.tsx", "export const Raw = ({ html }: { html: string }) => <p dangerouslySetInnerHTML={{ __html: html }} />;", syntax],
  [feature + "p17.tsx", "export const Red = () => <p style={{ margin: 0 }} />;", syntax],
  [feature + "p18.tsx", 'export const Go = () => <button type="button" />;', syntax],
  [feature + "p19.ts", 'import { useEffect } from "react";\nexport const useX = () => { useEffect(() => undefined, []); };', syntax],
  [feature + "p20.ts", "export const url: unknown = import.meta.env;", syntax],
  [feature + "p21.ts", 'import { useQuery } from "@tanstack/react-query";\nexport const useX = () => useQuery({ queryKey: ["x"], queryFn: () => 1 });', syntax],
  [feature + "p22.ts", "// eslint-disable-next-line eqeqeq\nexport const same = (a: string, b: string) => a == b;", "eqeqeq"],
  [feature + "p23.ts", "export const cast = (x: unknown) => x as string;", "@typescript-eslint/consistent-type-assertions"],
  [feature + "p24.ts", "export const loose = (x: any) => String(x);", "@typescript-eslint/no-explicit-any"],
  [feature + "p25.ts", "// @ts-ignore\nexport const one = 1;", "@typescript-eslint/ban-ts-comment"],
  [feature + "p26.ts", "export const go = () => { Promise.resolve(1); };", "@typescript-eslint/no-floating-promises"],
  [feature + "p27.tsx", 'import { useState } from "react";\nexport function Bad({ on }: { on: boolean }) {\n  if (on) useState(1);\n  return null;\n}', "react-hooks/rules-of-hooks"],
  [feature + "p28.tsx", 'export const Photo = () => <img src="/x.png" />;', "jsx-a11y/alt-text"],
  [feature + "p29.ts", "export const lines = [\n" + "  1,\n".repeat(260) + "];", "max-lines"],
  [feature + "p30.spec.ts", 'import { test } from "@playwright/test";\ntest("x", () => undefined);', "scaffold/imports"],
  [feature + "p31.spec.ts", 'import { test } from "../../../test/fixtures";\ntest.skip("x", () => undefined);', syntax],
  [feature + "p32.spec.ts", 'import { test } from "../../../test/fixtures";\ntest("x", async ({ page }) => {\n  await page.waitForTimeout(1);\n});', syntax],
];
withFiles(Object.fromEntries(broken), () => {
  const results = JSON.parse(lint("--format", "json", ".").output);
  const found = new Map(results.map((result) => [path.relative(".", result.filePath), result.messages.map((message) => message.ruleId)]));
  const missed = broken.filter(([file, , rule]) => !found.get(file)?.includes(rule));
  assert.deepEqual(missed.map(([file, , rule]) => `${file} should break ${rule}, got ${found.get(file)}`), []);
});

function refuses(files, expected) {
  const { status, output } = withFiles(files, check);
  assert.notEqual(status, 0, `Expected a refusal: ${expected}`);
  assert.ok(output.includes(expected), `Expected "${expected}" in:\n${output}`);
}
const manifest = JSON.parse(readFileSync("package.json", "utf8"));
const withPackage = (name, version) => JSON.stringify({ ...manifest, dependencies: { ...manifest.dependencies, [name]: version } });
const exceptions = (value) => ({ "exceptions.json": JSON.stringify(value) });
const css = feature + "p.module.css";
refuses({ "package.json": withPackage("axios", "1.0.0") }, "axios is outside the approved stack");
refuses({ "package.json": withPackage("react", "^19.3.1") }, "pin react to an exact version");
refuses({ [css]: ".a {\n  color: red;\n}" }, `${css}:2: take color from a color token`);
refuses({ [css]: ".a { background: #fff; }" }, "take background from a color token");
refuses({ [css]: ".a { padding: 13px; }" }, "take padding from a token");
refuses({ [css]: ".a { margin: 0 !important; }" }, "do not use !important");
refuses({ [feature + "p.css"]: ".a { margin: 0; }" }, "name it *.module.css");
refuses({ [feature + "p.js"]: "export const one = 1;" }, "write source files as .ts or .tsx");
refuses({ "src/features/other/other.ts": "export const one = 1;" }, "add other.spec.ts");
refuses({ "tsconfig.json": readFileSync("tsconfig.json", "utf8").replace('"types"', '"strict": false, "types"') }, "strict must stay true");
refuses({ "tsconfig.json": readFileSync("tsconfig.json", "utf8").replace('"src"', '"src/app"') }, "tsconfig.json leaves this file out");
refuses(exceptions({ lint: [{ file: "src/**", rule: "complexity", reason: "This is a long enough reason" }] }), "must be one existing file");
refuses(exceptions({ lint: [{ file: "src/app/app.tsx", rule: "complexity", reason: "legacy" }] }), "say in a sentence");
refuses(exceptions({ dependencies: { axios: "This is a long enough reason" } }), "Remove the exception");

// A recorded exception works, for that file and rule only.
const file = feature + "p01.ts";
withFiles({ [file]: "export const load = () => fetch(String(1 == 1));", ...exceptions({ lint: [{ file, rule: "eqeqeq", reason: "Shows that one recorded exception applies" }] }) }, () => {
  assert.equal(check().status, 0, check().output);
  const { output } = lint(file);
  assert.match(output, /no-restricted-globals/);
  assert.doesNotMatch(output, /eqeqeq/);
});

const unused = withFiles({ [feature + "unused.ts"]: "export const one = 1;" }, () => run("node_modules/.bin/knip", "--config", "../.scaffold/web/knip.json", "--no-progress"));
assert.notEqual(unused.status, 0);
assert.match(unused.output, /unused\.ts/);

const spec = feature + "p.spec.ts";
const typo = withFiles({ [feature + "typo.tsx"]: 'import { useTranslation } from "react-i18next";\nexport const X = () => useTranslation("approvals").t("lodaing");' }, () => run("node_modules/.bin/tsc"));
assert.match(typo.output, /typo\.tsx.*error/);

// The browser fixtures must catch what a test does not look for.
const page = (body) => `import { test } from "../../../test/fixtures";
test("p", async ({ page, api }) => {
  api.answer("/approvals", { body: [] });
  await page.goto("/");
  await page.getByText("No approvals yet.").waitFor();
  await page.evaluate(() => { ${body} });
});`;
for (const [body, expected] of [
  ['document.querySelector("main")?.append(document.createElement("input"));', /label: /],
  ['console.error("broken render");', /broken render/],
  ['const wide = document.createElement("div"); wide.setAttribute("style", "width:3000px;height:1px"); document.body.append(wide);', /wider than the screen/],
  ['void fetch("http://api.invalid/unknown").catch(() => undefined);', /No answer for \/unknown/],
]) {
  const { status, output } = withFiles({ [spec]: page(body) }, () => run("node_modules/.bin/playwright", "test", "p.spec.ts", "--project", "phone"));
  assert.notEqual(status, 0, `Expected the fixtures to fail on: ${body}`);
  assert.match(output, expected);
}
console.log(`Frontend rules refused ${broken.length} lint, 14 project and 6 test violations`);
