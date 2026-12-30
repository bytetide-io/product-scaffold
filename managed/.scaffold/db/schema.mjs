// Keeps database/schema, one current file per table, view and function, and the Sqitch
// migrations telling the same story. Run it with make schema-check and make migration.
// It works in scratch databases next to the development one and never changes that one.
import { execFileSync, spawnSync } from "node:child_process";
import { appendFileSync, existsSync, readFileSync, readdirSync, writeFileSync } from "node:fs";
import path from "node:path";

const here = import.meta.dirname;
const root = "database/schema";
const compose = ["compose", "--env-file", ".scaffold/images.env"];
const conf = readFileSync("database/sqitch.conf", "utf8");
const target = conf.match(/^\s*target\s*=\s*(\S+)/m)?.[1] ?? fail("database/sqitch.conf names no target");
const migrator = new URL(target.replace(/^db:/, "")).username;
const development = target.split("/").pop();
const owner = "app_owner";

function fail(message) {
  console.error(message);
  process.exit(1);
}

function docker(args, input, allowFailure = false) {
  const result = spawnSync("docker", [...compose, ...args], { input, encoding: "utf8", maxBuffer: 1 << 28 });
  if (result.error) fail(`Docker did not start: ${result.error.message}`);
  if (result.status !== 0 && !allowFailure) fail((result.stderr || result.stdout).trim());
  return result;
}

function psql(database, sql, { role, stop = true, single = false, allowFailure = false } = {}) {
  const login = role ? ["-e", `PGOPTIONS=-c role=${role}`] : [];
  return docker(["exec", "-T", ...login, "db", "psql", "-XqAtb", "-v", `ON_ERROR_STOP=${stop ? 1 : 0}`,
    ...(single ? ["-1"] : []), "-U", "postgres", "-d", database, "-f", "-"], sql, allowFailure);
}

const scratch = (name) => `scratch_${name}`;
const used = new Set();
function create(name, options = `OWNER ${migrator}`) {
  const database = scratch(name);
  psql("postgres", `SET client_min_messages = error;\nDROP DATABASE IF EXISTS ${database} WITH (FORCE);\nCREATE DATABASE ${database} ${options};`);
  used.add(database);
  return database;
}
process.on("exit", () => {
  if (!used.size) return;
  spawnSync("docker", [...compose, "exec", "-T", "db", "psql", "-Xq", "-U", "postgres", "-d", "postgres", "-f", "-"],
    { input: [...used].map((name) => `DROP DATABASE IF EXISTS ${name} WITH (FORCE);\n`).join("") });
});

/** Builds a database from the schema files. Files may come in any order: a statement that
 * needs something from another file is tried again until nothing more succeeds. */
function buildFromFiles() {
  const database = create("files");
  const files = readdirSync(root, { recursive: true }).filter((file) => file.endsWith(".sql")).sort();
  if (!files.length) fail(`${root} has no files`);
  const settings = "SET search_path = pg_catalog, pg_temp;\nSET client_min_messages = warning;\n";
  const first = "schemas.sql";
  if (files.includes(first)) {
    const result = psql(database, settings + readFileSync(path.join(root, first), "utf8"), { role: migrator, allowFailure: true });
    if (result.status !== 0) fail(`${root}/${first}\n${result.stderr.trim()}`);
  }

  // A command is created by the role it runs as. That role may create objects only here.
  const creators = new Map();
  let pending = files.filter((file) => file !== first).map((file) => {
    const text = readFileSync(path.join(root, file), "utf8");
    for (const [, role] of text.matchAll(/^SET ROLE (\w+);/gm)) {
      const schema = file.split(path.sep)[0];
      creators.set(`${role} ${schema}`, { role, schema });
    }
    return { file, start: 1, text, role: owner };
  });
  const boundary = "-- The next schema file starts here.";
  const undo = [];
  for (const { role, schema } of creators.values()) {
    for (const right of ["USAGE", "CREATE"]) {
      const has = psql(database, `SELECT has_schema_privilege('${role}', '${schema}', '${right}');`).stdout.trim();
      if (has === "t") continue;
      psql(database, `GRANT ${right} ON SCHEMA ${schema} TO ${role};`, { role: owner });
      undo.push(`REVOKE ${right} ON SCHEMA ${schema} FROM ${role};`);
    }
  }

  for (;;) {
    let line = 0;
    let script = "";
    const add = (text) => { script += text; line += text.split("\n").length - 1; };
    add(settings);
    for (const piece of pending) {
      add(`${boundary}\nRESET ROLE;\nSET ROLE ${piece.role};\n`);
      piece.first = line + 1;
      add(piece.text.endsWith("\n") ? piece.text : `${piece.text}\n`);
      piece.last = line;
    }
    const { stderr } = psql(database, script, { stop: false, allowFailure: true });
    const failures = [];
    for (const [, number, error, statement] of stderr.matchAll(
      /^psql:<stdin>:(\d+): (?:ERROR|FATAL):  ([\s\S]*?)\n(?:psql:<stdin>:\d+: )?STATEMENT:  ([\s\S]*?)(?=\npsql:<stdin>:|\n*$(?![\s\S]))/gm)) {
      const holds = (at) => pending.find((p) => p.first <= at && at <= p.last);
      if (statement.includes(boundary)) {
        const begins = Number(number) - statement.trimEnd().split("\n").length + 1;
        fail(`${root}/${(holds(begins) ?? pending[0]).file}: a statement or a quote is not finished.`);
      }
      const piece = holds(Number(number));
      if (!piece) fail(stderr.trim());
      const at = Number(number) - piece.first;
      const before = piece.text.split("\n").slice(0, at + 1).join("\n");
      // psql counts to the end of the statement. People look for its first line.
      const line = piece.start + at - statement.trimEnd().split("\n").length + 1;
      const role = [...before.matchAll(/^SET ROLE (\w+);/gm)].pop()?.[1] ?? piece.role;
      failures.push({ file: piece.file, start: line, text: statement.trimEnd(), role, error });
    }
    if (!failures.length && /^psql:.*(ERROR|FATAL)/m.test(stderr)) fail(stderr.trim());
    if (!failures.length) break;
    if (failures.length === pending.length && pending.every((p) => p.error)) {
      // One mistake makes everything that depends on it fail too, so show the cause alone.
      const causes = failures.filter((f) => !/^(relation|function|view|table) .* does not exist/.test(f.error));
      const shown = causes.length ? causes : failures;
      const more = failures.length - shown.length;
      fail(shown.map((f) => `${root}/${f.file}:${f.start}: ${f.error}`).join("\n") +
        (more ? `\n${more} more ${more === 1 ? "statement needs" : "statements need"} what these define.` : ""));
    }
    pending = failures;
  }
  if (undo.length) psql(database, undo.join("\n"), { role: owner });
  return database;
}

function facts(database) {
  const rows = psql(database, readFileSync(path.join(here, "facts.sql"), "utf8")).stdout.trim().split("\n").filter(Boolean);
  return new Map(rows.map((row) => JSON.parse(row)).map((fact) => [`${fact.kind} ${fact.object}: ${fact.part}`, fact]));
}

function compare(from, to) {
  const [a, b] = [facts(from), facts(to)];
  return [...new Set([...a.keys(), ...b.keys()])].sort()
    .filter((key) => a.get(key)?.value !== b.get(key)?.value)
    .map((key) => ({ key, ...(b.get(key) ?? a.get(key)), from: a.get(key)?.value, to: b.get(key)?.value }));
}

function describe(differences, from, to) {
  const show = (value) => (value === undefined ? "(none)" : value.trim().replace(/\n/g, "\n      "));
  return differences.map((d) => `  ${d.key}\n    ${from}: ${show(d.from)}\n    ${to}: ${show(d.to)}`).join("\n");
}

/** Takes out what a recreated view has anyway: its owner's own rights, and the block that
 * clears rights nobody has. The comparison at the end would show it if one mattered. */
const tidy = (sql) => sql.split("\n").filter((line) =>
  !new RegExp(`^grant \\w+ on .* to ${owner};$`).test(line) && !/^do \$\$ declare g text; begin for g in .* end \$\$;$/.test(line)).join("\n");

/** sqiff prints a heading, notes and SQL for each step. */
function planSteps(from, to) {
  const url = (database) => `host=db user=postgres dbname=${database}`;
  const password = docker(["exec", "-T", "db", "printenv", "POSTGRES_PASSWORD"]).stdout.trim();
  const output = docker(["run", "--rm", "-T", "-e", `PGPASSWORD=${password}`, "sqiff", "plan", "--exclude-schema", "sqitch", "--from", url(from), "--to", url(to)]).stdout;
  const steps = [];
  let quote = null;
  let blank = true;
  for (const line of output.split("\n")) {
    if (!quote && blank && /^-- [a-z][a-z ]* \S/.test(line)) steps.push({ heading: line, notes: [], sql: "" });
    else if (!quote && steps.length && !steps.at(-1).sql && line.startsWith("-- ")) steps.at(-1).notes.push(line.slice(3));
    else if (steps.length) {
      steps.at(-1).sql += `${line}\n`;
      for (const tag of line.match(/\$\w*\$/g) ?? []) quote = quote === tag ? null : quote ?? tag;
    }
    blank = line === "";
  }
  return steps.map((step) => ({
    heading: step.heading,
    hazards: step.notes.filter((note) => !["own transaction", "outside a transaction"].includes(note)),
    mode: step.notes.includes("outside a transaction") ? "none" : step.notes.includes("own transaction") ? "own" : "shared",
    sql: tidy(step.sql.trim()),
  })).filter((step) => step.sql)
    // Fewer parts to deploy: first what fits in one transaction, then what cannot.
    .sort((a, b) => ["shared", "own", "none"].indexOf(a.mode) - ["shared", "own", "none"].indexOf(b.mode));
}

const ownedKinds = { table: "TABLE", view: "VIEW", "materialized view": "MATERIALIZED VIEW", sequence: "SEQUENCE" };
const letters = { r: "SELECT", a: "INSERT", w: "UPDATE", x: "REFERENCES" };

/** sqiff does not compare owners or the grants on single columns. */
function missingSteps(from, to) {
  const target = facts(to);
  return compare(from, to).flatMap((d) => {
    const step = (sql, as) => [{ heading: `-- ${d.kind} ${d.object}`, hazards: [], mode: "shared", sql, as }];
    if (d.part === "owner" && d.to && d.from) {
      const kind = d.kind === "relation" ? ownedKinds[target.get(`relation ${d.object}: kind`).value] : d.kind.toUpperCase();
      if (!kind) return [];
      const schema = d.kind === "schema" ? null : d.object.split(".")[0];
      const alter = `ALTER ${kind} ${d.object} OWNER TO ${d.to};`;
      // The new owner needs CREATE for a moment. Most have it, and then nothing is granted.
      const allowed = !schema || psql(from, `SELECT has_schema_privilege('${d.to}', '${schema}', 'CREATE');`).stdout.trim() === "t";
      return step(allowed ? alter : `GRANT CREATE ON SCHEMA ${schema} TO ${d.to};\n${alter}\nREVOKE CREATE ON SCHEMA ${schema} FROM ${d.to};`, migrator);
    }
    if (d.kind === "column" && d.part === "grants") {
      const parse = (value) => new Set((value ?? "").split(", ").filter(Boolean).flatMap((entry) => {
        const [, grantee, rights] = entry.match(/^(.*?)=([^/]*)\//);
        return [...rights].filter((r) => letters[r]).map((r) => `${letters[r]} ${grantee || "PUBLIC"}`);
      }));
      const [has, wants] = [parse(d.from), parse(d.to)];
      const dot = d.object.lastIndexOf(".");
      const [relation, column] = [d.object.slice(0, dot), d.object.slice(dot + 1)];
      const sql = (verb, word, list) => list.map((entry) => {
        const [right, grantee] = entry.split(" ");
        return `${verb} ${right} (${column}) ON ${relation} ${word} ${grantee};`;
      });
      const lines = [...sql("REVOKE", "FROM", [...has].filter((x) => !wants.has(x))), ...sql("GRANT", "TO", [...wants].filter((x) => !has.has(x)))];
      return lines.length ? step(lines.join("\n")) : [];
    }
    return [];
  });
}

/** Runs steps in order. One that fails is tried again after the others, because sqiff can
 * drop a function before the trigger that uses it. Returns the order that worked. */
function apply(database, steps) {
  const done = [];
  let pending = steps;
  while (pending.length) {
    const failed = [];
    for (const step of pending) {
      const roles = step.as ? [step.as] : [owner, migrator];
      let error;
      for (const role of roles) {
        const result = psql(database, step.sql, { role, single: step.mode !== "none", allowFailure: true });
        if (result.status === 0) { done.push({ ...step, as: role }); error = null; break; }
        error ??= result.stderr;
      }
      if (error) failed.push({ ...step, error });
    }
    if (failed.length === pending.length) return { done, failed };
    pending = failed;
  }
  return { done, failed: [] };
}

function generate(from, to, renames = []) {
  const before = apply(from, renames);
  if (before.failed.length) fail(before.failed[0].error.trim());
  const main = apply(from, planSteps(from, to));
  const rest = apply(from, missingSteps(from, to));
  const shared = main.done.findLastIndex((step) => step.mode === "shared") + 1;
  return { steps: [...before.done, ...main.done.slice(0, shared), ...rest.done, ...main.done.slice(shared)], failed: [...main.failed, ...rest.failed] };
}

/** Migrations sign in as the migration role, so each step names the role it needs. */
function render(steps) {
  let sql = "";
  let open = null;
  let role = migrator;
  const close = () => { if (open) sql += "COMMIT;\n"; open = null; };
  for (const step of steps) {
    if (step.mode === "none" || step.mode === "own" || open !== "shared") {
      close();
      if (step.mode !== "none") { sql += "BEGIN;\n"; open = step.mode; }
      role = migrator;
      if (step.mode === "none") sql += step.as === migrator ? "RESET ROLE;\n" : `SET ROLE ${step.as};\n`;
    }
    if (step.mode !== "none" && role !== step.as) {
      sql += step.as === migrator ? "RESET ROLE;\n" : `SET LOCAL ROLE ${step.as};\n`;
      role = step.as;
    }
    sql += `${step.heading}\n${step.hazards.map((hazard) => `-- ${hazard}\n`).join("")}${step.sql}\n`;
  }
  close();
  return sql;
}

/** Changes that need their own deployment step, such as building an index without
 * blocking writes, become Sqitch changes of their own. A failed one can then run again. */
function units(steps) {
  const result = [];
  for (const step of steps) {
    if (step.mode === "shared" && result.at(-1)?.[0].mode === "shared") result.at(-1).push(step);
    else result.push([step]);
  }
  return result;
}

function verification(from, to) {
  const lines = new Set();
  for (const d of compare(from, to)) {
    if (d.to === undefined) continue;
    if (d.kind === "column") {
      const dot = d.object.lastIndexOf(".");
      lines.add(`SELECT ${d.object.slice(dot + 1)} FROM ${d.object.slice(0, dot)} WHERE false;`);
    } else if (d.kind === "function") lines.add(`SELECT '${d.object.replace(/'/g, "''")}'::regprocedure;`);
    else if (d.kind === "relation") lines.add(`SELECT '${d.object.replace(/'/g, "''")}'::regclass;`);
  }
  return `BEGIN;\n${[...lines].map((line) => `${line}\n`).join("")}ROLLBACK;\n`;
}

function check() {
  const files = buildFromFiles();
  const differences = compare(development, files);
  if (!differences.length) return console.log("The schema files and the migrations describe the same database.");
  fail(`The migrations and ${root} do not agree:\n${describe(differences, "migrations", "files")}\n` +
    "Run make migration NAME=what_changed after editing a file. Never change the database without changing its file.");
}

function migration(name) {
  if (!/^[a-z][a-z0-9_]*$/.test(name ?? "")) fail("Name the change, such as make migration NAME=add_due_date");
  const planFile = "database/sqitch.plan";
  const planText = readFileSync(planFile, "utf8");
  const changes = planText.split("\n").filter((line) => /^[^%@#\s]/.test(line)).map((line) => line.split(" ")[0]);
  if (changes.some((change) => change === name || new RegExp(`^${name}_\\d+$`).test(change))) {
    fail(`${name} is already in ${planFile}. Choose another name. To make an unmerged change again, revert it with ` +
      "docker compose --env-file .scaffold/images.env run --rm sqitch revert --to CHANGE_BEFORE_IT, then delete its three files and its plan line.");
  }
  const files = buildFromFiles();
  const old = create("migrations");
  docker(["run", "--rm", "-T", "sqitch", "deploy", target.replace(/[^/]+$/, old)]);
  if (!compare(old, files).length) return console.log(`Nothing to do. ${root} matches the migrations.`);

  const rename = (relation, before, after) => ({ heading: `-- table column ${relation}.${after}`, hazards: ["hazard: breaks running code that still uses the old name"],
      mode: "shared", sql: `ALTER TABLE ${relation} RENAME COLUMN ${before} TO ${after};` });
  const pairs = (process.env.RENAME ?? "").split(/[\s,]+/).filter(Boolean).map((entry) =>
    entry.match(/^(\w+\.\w+)\.(\w+):(\w+)$/)?.slice(1) ?? fail("Write RENAME=schema.table.old:new"));
  const renames = pairs.map(([relation, before, after]) => rename(relation, before, after));
  const renamesBack = pairs.toReversed().map(([relation, before, after]) => rename(relation, after, before));
  const work = create("work", `TEMPLATE ${old} OWNER ${migrator}`);
  const { steps, failed } = generate(work, files, renames);
  const losing = [...steps, ...failed].filter((step) => step.hazards.some((hazard) => /deletes data/.test(hazard)));
  if (losing.length && process.env.DROP !== "yes") {
    fail(`This would delete data:\n${losing.map((step) => step.heading.replace("-- ", "  ")).join("\n")}\n` +
      "If a column was renamed, add RENAME=schema.table.old:new. If the data should go, add DROP=yes. Nothing was written.");
  }

  // Replay each part, and write an undo script that provably leads back to where it began.
  const parts = units(steps);
  let previous = changes.at(-1);
  const problems = [];
  let state = create("state", `TEMPLATE ${old} OWNER ${migrator}`);
  const git = (key, fallback) => {
    try { return execFileSync("git", ["config", key], { encoding: "utf8" }).trim() || fallback; } catch { return fallback; }
  };
  const planner = `${git("user.name", "Developer")} <${git("user.email", "developer@example.invalid")}>`;
  parts.forEach((part, index) => {
    const change = index ? `${name}_${index + 1}` : name;
    const start = create("start", `TEMPLATE ${state} OWNER ${migrator}`);
    apply(state, part);
    const back = create("back", `TEMPLATE ${state} OWNER ${migrator}`);
    const undo = generate(back, start, index ? [] : renamesBack);
    // PostgreSQL cannot make a checked constraint unchecked again. That is no loss.
    const left = compare(back, start).filter((d) => !(d.kind === "constraint" && d.to === `${d.from} NOT VALID`));
    if (left.length) problems.push(`Finish database/revert/${change}.sql by hand. It leaves:\n${describe(left, "after the revert", "before the change")}`);
    writeFileSync(`database/deploy/${change}.sql`, render(part));
    writeFileSync(`database/revert/${change}.sql`, render(undo.steps));
    writeFileSync(`database/verify/${change}.sql`, verification(start, state));
    const time = new Date().toISOString().replace(/\.\d+Z$/, "Z");
    appendFileSync(planFile, `${change} [${previous}] ${time} ${planner} # ${name.replace(/_/g, " ")}\n`);
    previous = change;
    console.log(`Wrote database/{deploy,revert,verify}/${change}.sql`);
  });
  const left = compare(state, files);
  if (left.length || failed.length) {
    problems.unshift(`Finish database/deploy/${previous}.sql by hand.\n${failed.map((step) => `  ${step.heading.slice(3)}: ${step.error.trim().split("\n")[0]}\n`).join("")}` +
      describe(left, "after the migration", "in the files"));
  }
  const hazards = new Set(steps.flatMap((step) => step.hazards.map((hazard) => `  ${step.heading.slice(3)}: ${hazard.replace("hazard: ", "")}`)));
  if (hazards.size) console.log(`Read these before you merge:\n${[...hazards].join("\n")}`);
  if (problems.length) fail(problems.join("\n"));
  console.log("Checked on a scratch database: the migration leads to the files, and its undo script leads back.");
}

if (!existsSync(root)) fail(`${root} does not exist`);
const [command, name] = process.argv.slice(2);
if (command === "check") check();
else if (command === "migration") migration(name);
else fail("usage: schema.mjs check | migration NAME");
