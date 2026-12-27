// Frontend checks that need the whole project rather than one source file.
// Run from web/ with make web-check.
import { execFileSync } from "node:child_process";
import { existsSync, readFileSync, readdirSync } from "node:fs";
import path from "node:path";
import { readExceptions } from "./exceptions.mjs";

// The approved runtime stack. Another package needs a reason in exceptions.json.
const stack = ["@tanstack/react-query", "@tanstack/react-router", "i18next", "react", "react-dom", "react-i18next"];

const { dependencies: extra, problems } = readExceptions();
const pkg = JSON.parse(readFileSync("package.json", "utf8"));
for (const name of Object.keys(pkg.dependencies ?? {})) {
  if (!stack.includes(name) && !Object.hasOwn(extra, name)) {
    problems.push(`package.json: ${name} is outside the approved stack. Use the platform or the stack, or record why in exceptions.json`);
  }
}
for (const name of Object.keys(extra)) {
  if (!pkg.dependencies?.[name]) problems.push(`exceptions.json: ${name} is not a dependency. Remove the exception`);
}
for (const [name, version] of Object.entries({ ...pkg.dependencies, ...pkg.devDependencies })) {
  if (!/^\d+\.\d+\.\d+(-[\w.]+)?$/.test(version)) problems.push(`package.json: pin ${name} to an exact version`);
}

// TypeScript must be at least as strict as the shared configuration.
const wanted = JSON.parse(readFileSync(path.join(import.meta.dirname, "tsconfig.json"), "utf8")).compilerOptions;
const config = JSON.parse(execFileSync("node_modules/.bin/tsc", ["--showConfig"], { encoding: "utf8" }));
for (const [option, value] of Object.entries(wanted)) {
  if (typeof value === "boolean" && option !== "skipLibCheck" && config.compilerOptions[option] !== value) {
    problems.push(`tsconfig.json: ${option} must stay ${value}. Extend ../.scaffold/web/tsconfig.json`);
  }
}

const files = readdirSync("src", { recursive: true, withFileTypes: true })
  .filter((entry) => entry.isFile())
  .map((entry) => path.join(entry.parentPath, entry.name).split(path.sep).join("/"));
const compiled = new Set((config.files ?? []).map((file) => path.posix.normalize(file)));
for (const file of files) {
  if (/\.[cm]?jsx?$|\.[cm]ts$/.test(file)) problems.push(`${file}: write source files as .ts or .tsx`);
  if (/\.tsx?$/.test(file) && !compiled.has(file)) problems.push(`${file}: tsconfig.json leaves this file out`);
  if (/\.(scss|sass|less|styl)$/.test(file)) problems.push(`${file}: use a CSS module`);
  if (file.endsWith(".css")) styles(file);
}

// Colors, spacing and text sizes come from the tokens, so screens stay consistent.
function styles(file) {
  if (file === "src/shared/ui/tokens.css") return;
  if (!file.endsWith(".module.css")) problems.push(`${file}: name it *.module.css. Only shared/ui/tokens.css is global`);
  const css = readFileSync(file, "utf8").replace(/\/\*[\s\S]*?\*\//g, (comment) => comment.replace(/[^\n]/g, " "));
  const report = (index, text) => problems.push(`${file}:${css.slice(0, index).split("\n").length}: ${text}`);
  for (const match of css.matchAll(/(?<=[{;]\s*)([\w-]+)\s*:\s*([^;{}]+)/g)) {
    const [, property, value] = match;
    if (/!important/.test(value)) report(match.index, "do not use !important. Lower the other selector's specificity");
    const literalColor = /#[\da-f]{3,8}\b|\b(rgba?|hsla?|hwb|lab|lch|oklab|oklch|color)\(/i.test(value);
    const colorOnly = /^(color|background-color|fill|stroke|(border|outline|accent|caret)(-\w+)*-color)$/.test(property);
    const allowed = /var\(--|^(inherit|currentcolor|transparent|none|unset|initial)$/i.test(value.trim());
    if (literalColor || (colorOnly && !allowed)) report(match.index, `take ${property} from a color token in shared/ui/tokens.css`);
    if (/^(font-size|font-family|gap|(row|column)-gap|(margin|padding)(-[\w-]+)?)$/.test(property) && /\d(px|r?em)\b|^[^v]*sans/.test(value)) {
      report(match.index, `take ${property} from a token in shared/ui/tokens.css`);
    }
  }
}

if (existsSync("src/features")) {
  for (const feature of readdirSync("src/features", { withFileTypes: true }).filter((entry) => entry.isDirectory())) {
    const folder = `src/features/${feature.name}/`;
    if (!files.some((file) => file.startsWith(folder) && file.endsWith(".spec.ts"))) {
      problems.push(`${folder}: add ${feature.name}.spec.ts that covers loading, empty, error, refused and done`);
    }
  }
}

for (const problem of problems) console.error(problem);
if (problems.length) process.exit(1);
