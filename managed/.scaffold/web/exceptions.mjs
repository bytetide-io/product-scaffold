// The product's recorded exceptions to the shared frontend rules. Each one names
// a file or package and says why, so it shows up as a line to review in the PR.
import { existsSync, readFileSync } from "node:fs";

export function readExceptions(file = "exceptions.json") {
  const { dependencies = {}, lint = [], ...unknown } = existsSync(file) ? JSON.parse(readFileSync(file, "utf8")) : {};
  const problems = Object.keys(unknown).map((key) => `${file}: unknown key "${key}"`);
  const explained = (reason) => typeof reason === "string" && reason.trim().length >= 20;
  for (const [name, reason] of Object.entries(dependencies)) {
    if (!explained(reason)) problems.push(`${file}: say in a sentence why the stack needs ${name}`);
  }
  for (const { file: target, rule, reason } of lint) {
    if (typeof target !== "string" || /[*?{}[\]!()]/.test(target) || !existsSync(target)) problems.push(`${file}: "${target}" must be one existing file`);
    if (typeof rule !== "string" || !rule) problems.push(`${file}: name the rule that ${target} may break`);
    if (!explained(reason)) problems.push(`${file}: say in a sentence why ${target} may break ${rule}`);
  }
  return { dependencies, lint, problems };
}
