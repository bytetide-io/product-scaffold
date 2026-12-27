// Shared frontend lint rules. Run from web/ with make web-check.
// Inline disable comments have no effect. Record an exception in web/exceptions.json.
import { readFileSync } from "node:fs";
import { createRequire } from "node:module";
import path from "node:path";
import { readExceptions } from "./exceptions.mjs";
import { rules } from "./rules.mjs";

// The plugins are installed in web/, not next to this file.
const web = path.resolve(import.meta.dirname, "../../web");
const require = createRequire(path.join(web, "package.json"));
const { defineConfig } = require("eslint/config");
const tseslint = require("typescript-eslint");
const reactHooks = require("eslint-plugin-react-hooks");
const jsxA11y = require("eslint-plugin-jsx-a11y");
const query = require("@tanstack/eslint-plugin-query");

const { dependencies = {} } = JSON.parse(readFileSync(path.join(web, "package.json"), "utf8"));
const asErrors = (preset) => Object.fromEntries(Object.entries(preset).map(([rule, level]) => [rule, level === "warn" ? "error" : level]));

const storage = "Only shared/session.ts holds browser state. Keep server data in TanStack Query.";
const network = "Only shared/api/client.ts makes requests. Use a generated view or command in the feature's queries.ts.";
const restricted = { fetch: network, XMLHttpRequest: network, WebSocket: network, EventSource: network, localStorage: storage, sessionStorage: storage, indexedDB: storage };
const globals = (names) => ["error", ...names.map((name) => ({ name, message: restricted[name] })), { name: "process", message: "Browser code has no process. Pass configuration through shared/api/client.ts." }];
const properties = (names) => [
  "error",
  ...["window", "globalThis", "self"].flatMap((object) => names.map((property) => ({ object, property, message: restricted[property] }))),
  { object: "document", property: "cookie", message: storage },
  { object: "navigator", property: "sendBeacon", message: network },
];
const limits = (names) => ({ "no-restricted-globals": globals(names), "no-restricted-properties": properties(names) });

const syntax = [
  { selector: "ExportDefaultDeclaration", message: "Use a named export, so one search finds every use." },
  { selector: "ExportAllDeclaration", message: "Do not re-export. Import from the file that defines the code." },
  { selector: "ExportNamedDeclaration[source]", message: "Do not re-export. Import from the file that defines the code." },
  { selector: "TSEnumDeclaration", message: "Use a union of string literals." },
  { selector: "JSXAttribute[name.name='dangerouslySetInnerHTML']", message: "Render text as JSX. Raw HTML lets stored data run as script." },
  { selector: "AssignmentExpression[left.property.name=/^(inner|outer)HTML$/]", message: "Render with JSX. Raw HTML lets stored data run as script." },
  { selector: "JSXAttribute[name.name='style']", message: "Use a CSS module with the tokens from shared/ui/tokens.css." },
];
const environment = { selector: "MemberExpression[object.type='MetaProperty'][property.name='env']", message: "Only shared/api/client.ts reads the environment. Everything in it is public." };
const effect = {
  selector: "ImportSpecifier[imported.name=/^use(Layout|Insertion)?Effect$/], MemberExpression[object.name='React'][property.name=/Effect$/]",
  message: "Read data with useQuery, act in the event handler and compute the rest while rendering. Wrap a real outside system in a hook in shared/.",
};
const controls = {
  selector: "JSXOpeningElement[name.name=/^(button|input|select|textarea|dialog)$/]",
  message: "Use the control from shared/ui, or add one there, so every screen looks and behaves the same.",
};
const inlineQuery = {
  selector: "CallExpression[callee.name=/^use(Suspense|Infinite|SuspenseInfinite)?(Query|Queries)$/] > ObjectExpression > Property[key.name=/^query(Key|Fn)$/]",
  message: "Define the query with queryOptions in the feature's queries.ts and pass it here.",
};

export default defineConfig([
  { ignores: ["dist/", "test-results/", "playwright-report/", "src/shared/api/generated.ts", "**/*.{js,mjs,cjs}"] },
  { linterOptions: { noInlineConfig: true, reportUnusedDisableDirectives: "off" } },
  {
    files: ["**/*.{ts,tsx}"],
    extends: [tseslint.configs.strictTypeChecked],
    languageOptions: { parserOptions: { projectService: true, tsconfigRootDir: web } },
    rules: {
      eqeqeq: "error",
      "no-console": "error",
      "max-lines": ["error", { max: 250, skipBlankLines: true, skipComments: true }],
      "max-lines-per-function": ["error", { max: 80, skipBlankLines: true, skipComments: true }],
      "max-depth": ["error", 3],
      "max-params": ["error", 3],
      complexity: ["error", 12],
      "@typescript-eslint/ban-ts-comment": ["error", { "ts-expect-error": true, "ts-ignore": true, "ts-nocheck": true, "ts-check": false }],
      "@typescript-eslint/consistent-type-assertions": ["error", { assertionStyle: "never" }],
      "@typescript-eslint/consistent-type-imports": ["error", { fixStyle: "inline-type-imports" }],
      "@typescript-eslint/restrict-template-expressions": ["error", { allowNumber: true }],
      "@typescript-eslint/switch-exhaustiveness-check": "error",
    },
  },
  {
    files: ["src/**/*.{ts,tsx}"],
    extends: [jsxA11y.flatConfigs.strict, query.configs["flat/recommended-strict"]],
    plugins: { "react-hooks": reactHooks, scaffold: { rules } },
    rules: {
      ...asErrors(reactHooks.configs.flat.recommended.rules),
      ...limits(Object.keys(restricted)),
      "scaffold/file-names": "error",
      "scaffold/imports": ["error", { packages: Object.keys(dependencies) }],
      "scaffold/server-decides": "error",
      "scaffold/stable-request-key": "error",
      "scaffold/translated-text": "error",
      "no-restricted-syntax": ["error", ...syntax, environment, effect, controls, inlineQuery],
    },
  },
  { files: ["src/shared/**/*.{ts,tsx}"], rules: { "no-restricted-syntax": ["error", ...syntax, environment, inlineQuery] } },
  { files: ["src/shared/session.ts"], rules: limits(["fetch", "XMLHttpRequest", "WebSocket", "EventSource"]) },
  {
    files: ["src/shared/api/client.ts"],
    rules: { ...limits(["localStorage", "sessionStorage", "indexedDB"]), "no-restricted-syntax": ["error", ...syntax] },
  },
  {
    files: ["src/**/*.spec.ts", "test/**/*.ts"],
    rules: {
      "max-lines-per-function": "off",
      "react-hooks/rules-of-hooks": "off",
      "scaffold/server-decides": "off",
      "no-restricted-syntax": [
        "error",
        { selector: "CallExpression[callee.object.name=/^(test|describe)$/][callee.property.name=/^(only|skip|fixme|fail)$/]", message: "Fix the test or the code. Skipped tests hide regressions." },
        { selector: "CallExpression[callee.property.name=/^(waitForTimeout|waitForSelector)$/]", message: "Wait for what the user sees with await expect(locator)." },
        { selector: "CallExpression[callee.property.name='locator']", message: "Find elements as a user does, with getByRole, getByLabel or getByText." },
        { selector: "CallExpression[callee.property.name='getByTestId']", message: "Find elements as a user does, with getByRole, getByLabel or getByText." },
        { selector: "Property[key.name='force'][value.value=true]", message: "If a user cannot click it, the test should not either." },
      ],
    },
  },
  ...readExceptions(path.join(web, "exceptions.json")).lint.map(({ file, rule }) => ({ files: [file], rules: { [rule]: "off" } })),
]);
