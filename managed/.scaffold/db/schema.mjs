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

const run = `${Date.now().toString(36)}${process.pid.toString(36)}`;
const scratch = (name) => `scratch_${run}_${name}`;
const used = new Set();
function create(name, options = `OWNER ${migrator}`) {
  const database = scratch(name);
  used.add(database);
  psql("postgres", `SET client_min_messages = error;\nDROP DATABASE IF EXISTS ${database} WITH (FORCE);\nCREATE DATABASE ${database} ${options};`);
  return database;
}
// Ctrl-C stops the Docker command that is running, which ends this script through fail.
for (const signal of ["SIGINT", "SIGTERM"]) process.on(signal, () => process.exit(1));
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
  for (const file of files) {
    const code = readFileSync(path.join(root, file), "utf8").replace(/\$(\w*)\$[\s\S]*?\$\1\$/g, "''").replace(/--.*$/gm, "");
    const inOrder = file === "schemas.sql" ? /(?!)/ : /^\s*(ALTER DEFAULT PRIVILEGES)\b/im;
    const banned = code.match(inOrder) ?? code.match(/^\s*(?:GRANT|REVOKE)\b[^;]*?\b(ON ALL)\b/im) ??
      code.match(/^(RESET ROLE|SET LOCAL|DO|BEGIN(?=;)|COMMIT|INSERT|UPDATE|DELETE|TRUNCATE|COPY)\b/im);
    if (banned) fail(`${root}/${file}: ${banned[1].toUpperCase()} does not belong in a schema file. ${/INSERT|UPDATE|DELETE|TRUNCATE|COPY/i.test(banned[1])
      ? "Write rows in a migration." : /DEFAULT/i.test(banned[1]) ? "Put it in schemas.sql." : "Its result would depend on the order of the files. Name each object and role."}`);
  }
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

/** PostgreSQL prints IN (...) on a varchar column in another way after it reads its own
 * output back. Both forms mean the same, so bring them to one. */
function normal(value) {
  const literal = "'(?:[^']|'')*'::character varying(?:\\(\\d+\\))?";
  return value?.replace(new RegExp(`\\((${literal})\\)::text(?!\\[)|(${literal})::text(?!\\[)`, "g"), "$1$2")
    .replace(new RegExp(`\\((ARRAY\\[${literal}(?:, ${literal})*\\])\\)::text\\[\\]|(ARRAY\\[${literal}(?:, ${literal})*\\])::text\\[\\]`, "g"), "$1$2");
}

function compare(from, to) {
  const [a, b] = [facts(from), facts(to)];
  return [...new Set([...a.keys(), ...b.keys()])].sort()
    .filter((key) => normal(a.get(key)?.value) !== normal(b.get(key)?.value))
    .map((key) => ({ key, ...(b.get(key) ?? a.get(key)), from: a.get(key)?.value, to: b.get(key)?.value }));
}

function describe(differences, from, to) {
  const show = (value) => (value === undefined ? "(none)" : value.trim().replace(/\n/g, "\n      "));
  return differences.map((d) => `  ${d.key}\n    ${from}: ${show(d.from)}\n    ${to}: ${show(d.to)}`).join("\n");
}

const identifier = String.raw`(?:"(?:[^"]|"")*"|[^".\s]+)`;
const columnName = new RegExp(`^(${identifier}\\.${identifier})\\.(${identifier})$`);
const schemaOf = (object) => object.match(new RegExp(`^${identifier}`))[0];

/** Tells whether a line ends inside a quote, so SQL that looks like a heading is not one. */
function quoteAfter(line, quote) {
  for (let i = 0; i < line.length;) {
    if (quote) {
      if (quote === "E'" && line[i] === "\\") i += 2;
      else if (line.startsWith(quote.slice(-quote.length + (quote === "E'" ? 1 : 0)), i)) { i += quote === "E'" ? 1 : quote.length; quote = null; }
      else i += 1;
      continue;
    }
    if (line.startsWith("--", i)) return null;
    const open = line.slice(i).match(/^(?:\$\w*\$|[eE]'(?<!\w[eE]')|'|")/)?.[0];
    if (open) { quote = /^e'/i.test(open) ? "E'" : open; i += open.length; } else i += 1;
  }
  return quote;
}

const text = /^(?:text|character varying(?:\(\d+\))?)$/;
const integers = ["smallint", "integer", "bigint"];
/** Can this conversion only succeed or stop with an error, and never round or cut a value? */
function keepsValues(from, to, isEnum) {
  const scale = (type) => type === "numeric" ? Infinity : Number(type.match(/^numeric\(\d+,(-?\d+)\)$/)?.[1] ?? NaN);
  if (to === "text" || (text.test(to) && (text.test(from) || integers.includes(from) || from === "uuid"))) return true;
  if (integers.includes(from)) return integers.includes(to) || scale(to) >= 0;
  if (from.startsWith("numeric")) return scale(to) >= scale(from);
  if (text.test(from)) return to === "uuid" || isEnum; // A number would lose the zeros in 007.
  return from === "date" && to.startsWith("timestamp");
}

/** Corrects what sqiff would get wrong on a table with rows. */
function refine(step, current, target) {
  let { sql } = step;
  const hazards = [...step.hazards];
  let losing = hazards.some((hazard) => /deletes data/.test(hazard)) || /^drop sequence /m.test(sql) || /alter column \S+ drop identity;/.test(sql);
  if (losing && !hazards.length) hazards.push("hazard: deletes data");
  sql = sql.replace(/^(alter table (\S+) alter column (.+?) type (.+?)) using \3::\4;$/gm, (all, plain, relation, column, type) => {
    const old = (current.get(`column ${relation}.${column}: type`)?.value ?? "").replace(/ NOT NULL$/, "");
    if (!keepsValues(old, type, target.get(`type ${type}: definition`)?.value.startsWith("["))) {
      losing = true;
      hazards.push("hazard: can round or cut existing values");
      return all;
    }
    // An explicit cast cuts long text to fit. Without one, PostgreSQL stops with an error.
    return text.test(type) && type !== "text" ? `${plain};` : all;
  });
  // A build that failed leaves an invalid index. Remove it, so that deploying again works.
  sql = sql.replace(/^do \$\$\nbegin\n {4}if exists \([\s\S]*?to_regclass\('((?:[^']|'')+)'\)[\s\S]*?\nend\n\$\$;\n*/m,
    (_, index) => `drop index concurrently if exists ${index.replace(/''/g, "'")};\n`);
  // A recreated view has its owner's own rights anyway, and nobody else's yet.
  if (/^create (materialized )?view /m.test(sql)) {
    sql = sql.split("\n").filter((line) => !new RegExp(`^grant \\w+ on table .* to ${owner};$`).test(line) &&
      !/^do \$\$ declare g text; begin for g in .* end \$\$;$/.test(line)).join("\n");
  }
  return { ...step, sql, hazards, losing };
}

/** sqiff prints a heading, notes and SQL for each step. */
function planSteps(from, to) {
  const url = (database) => `host=db user=postgres dbname=${database}`;
  const password = docker(["exec", "-T", "db", "printenv", "POSTGRES_PASSWORD"]).stdout.trim();
  const output = docker(["run", "--rm", "-T", "-e", `PGPASSWORD=${password}`, "sqiff", "plan", "--exclude-schema", "sqitch",
    "--from", url(from), "--to", url(to)]).stdout;
  const steps = [];
  let quote = null;
  let blank = true;
  for (const line of output.split("\n")) {
    if (!quote && blank && /^-- [a-z][a-z ]* \S/.test(line)) steps.push({ heading: line, notes: [], sql: "" });
    else if (!quote && steps.length && !steps.at(-1).sql && line.startsWith("-- ")) steps.at(-1).notes.push(line.slice(3));
    else if (steps.length) {
      steps.at(-1).sql += `${line}\n`;
      quote = quoteAfter(`${line}\n`, quote);
    }
    blank = line === "";
  }
  const [current, target] = [facts(from), facts(to)];
  // sqiff sees the two ways of printing IN (...) as a change. Leave those objects alone.
  const same = new Set([...current.keys()].filter((key) => target.has(key) && current.get(key).value !== target.get(key).value &&
    normal(current.get(key).value) === normal(target.get(key).value)).map((key) => key.replace(/: \w+$/, "")));
  const unchanged = (heading) => {
    const [, kind, object] = heading.match(/^-- (table constraint|index|view|materialized view) (.+)$/) ?? [];
    if (!kind) return false;
    return same.has(kind === "table constraint" ? `constraint ${object.replace(columnName, "$1 $2")}` : `relation ${object}`);
  };
  return keepUnique(steps.filter((step) => !unchanged(step.heading)).map((step) => refine({
    heading: step.heading,
    hazards: step.notes.filter((note) => !["own transaction", "outside a transaction"].includes(note)),
    mode: step.notes.includes("outside a transaction") ? "none" : step.notes.includes("own transaction") ? "own" : "shared",
    sql: step.sql.trim(),
  }, current, target)).filter((step) => step.sql), current);
}

/** Replacing a unique or primary key must not leave the table without one while the new
 * index builds, or for good if the build fails. Build first, then swap in one transaction. */
function keepUnique(steps, current) {
  const result = [...steps];
  for (const drop of steps) {
    const [, relation, name] = drop.sql.match(/^alter table (\S+|\S*"[^;]*") drop constraint (\S+|"[^;]*");$/) ?? [];
    if (!name || !/^(UNIQUE|PRIMARY KEY)/.test(current.get(`constraint ${relation} ${name}: definition`)?.value ?? "")) continue;
    drop.late = true;
    const add = result.find((step) => step.sql.startsWith(`alter table ${relation} add constraint ${name} `) && step.sql.endsWith(` using index ${name};`));
    const build = result.find((step) => step.mode === "none" && step.sql.includes(`create unique index concurrently ${name} on `));
    if (!add || !build) continue;
    const plain = name.replace(/^"|"$/g, "").slice(0, 58);
    const fresh = name.startsWith('"') ? `"${plain}_new"` : `${plain}_new`;
    build.sql = build.sql.replace(/^drop index concurrently if exists .*;$/m, `drop index concurrently if exists ${schemaOf(relation)}.${fresh};`)
      .replace(`create unique index concurrently ${name} on `, `create unique index concurrently ${fresh} on `);
    // USING INDEX gives the new index the name of the constraint.
    add.sql = `${drop.sql}\n${add.sql.replace(new RegExp(` using index .*;$`), ` using index ${fresh};`)}`;
    result.splice(result.indexOf(drop), 1);
  }
  return result;
}

const ownedKinds = { table: "TABLE", view: "VIEW", "materialized view": "MATERIALIZED VIEW", sequence: "SEQUENCE" };
const rights = {
  relation: { r: "SELECT", a: "INSERT", w: "UPDATE", d: "DELETE", D: "TRUNCATE", x: "REFERENCES", t: "TRIGGER", m: "MAINTAIN", U: "USAGE" },
  column: { r: "SELECT", a: "INSERT", w: "UPDATE", x: "REFERENCES" },
  function: { X: "EXECUTE" },
  schema: { U: "USAGE", C: "CREATE" },
  type: { U: "USAGE" },
};

/** What sqiff leaves out: owners, the grants on single columns, and some revokes. Only for
 * objects that exist by now, so each part of a migration ends with the right access. */
function missingSteps(from, to, part) {
  const [current, target] = [facts(from), facts(to)];
  const exists = { relation: "kind", column: "type", function: "definition", schema: "owner", type: "definition" };
  return compare(from, to).flatMap((d) => {
    if (d.part !== part || !exists[d.kind]) return [];
    const [now, later] = [current, target].map((map) => map.get(`${d.kind} ${d.object}: ${exists[d.kind]}`)?.value);
    if (now === undefined || later === undefined) return [];
    // An old body must not run with the new owner or for the new callers.
    if (d.kind === "function" && now !== later) return [];
    const relationKind = d.kind === "relation" ? ownedKinds[later] : undefined;
    const kind = d.kind === "relation" ? relationKind : d.kind.toUpperCase();
    if (!kind) return [];
    const step = (sql, as) => [{ heading: `-- ${d.kind} ${d.object}`, hazards: [], mode: "shared", losing: false, sql, as }];
    if (part === "owner") {
      const alter = `ALTER ${kind} ${d.object} OWNER TO ${d.to};`;
      if (d.kind === "schema") return step(alter, migrator);
      const schema = schemaOf(d.object);
      // The new owner needs CREATE for a moment. Most have it, and then nothing is granted.
      const allowed = psql(from, `SELECT has_schema_privilege('${d.to}', '${schema}', 'CREATE');`).stdout.trim() === "t";
      return step(allowed ? alter : `GRANT CREATE ON SCHEMA ${schema} TO ${d.to};\n${alter}\nREVOKE CREATE ON SCHEMA ${schema} FROM ${d.to};`, migrator);
    }
    if (/\*/.test(`${d.from}${d.to}`)) return []; // Grant options are rare. Write them by hand.
    const parse = (value) => new Set((value ?? "").split(", ").filter(Boolean).flatMap((entry) => {
      const [, grantee, letters] = entry.match(/^(.*?)=([^/]*)\//);
      return [...letters].map((letter) => `${rights[d.kind][letter]} ${grantee || "PUBLIC"}`);
    }));
    const [has, wants] = [parse(d.from), parse(d.to)];
    const [, relation, column] = d.kind === "column" ? d.object.match(columnName) : [];
    const lines = (verb, word, list) => list.map((entry) => {
      const [right, grantee] = entry.split(" ");
      const on = d.kind === "column" ? `(${column}) ON ${relation}` : d.kind === "relation"
        ? `ON ${relationKind === "SEQUENCE" ? "SEQUENCE " : ""}${d.object}` : `ON ${kind} ${d.object}`;
      return `${verb} ${right} ${on} ${word} ${grantee};`;
    });
    const sql = [...lines("REVOKE", "FROM", [...has].filter((x) => !wants.has(x))), ...lines("GRANT", "TO", [...wants].filter((x) => !has.has(x)))];
    return sql.length ? step(sql.join("\n")) : [];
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
        if (result.status === 0) { done.push({ ...step, as: role, error: undefined }); error = null; break; }
        error ??= result.stderr;
      }
      if (error) failed.push({ ...step, error });
    }
    if (failed.length === pending.length) return { done, failed };
    pending = failed;
  }
  return { done, failed: [] };
}

/** Everything in one transaction comes first, with its owners and grants, so nobody gains
 * access between two parts. Then what cannot share a transaction and may fail on existing
 * rows. What loses data comes last, when nothing after it can fail. */
function generate(from, to, renames = []) {
  const start = apply(from, renames);
  if (start.failed.length) fail(start.failed[0].error.trim());
  const steps = start.done;
  let pending = planSteps(from, to);
  let refused = [];
  const attempt = (wanted, one = false) => {
    const chosen = pending.filter(wanted);
    let done = [];
    for (const group of one ? chosen.map((step) => [step]) : [chosen]) {
      const result = apply(from, group);
      for (const failure of result.failed) pending = pending.map((step) => (step.sql === failure.sql && step.heading === failure.heading ? { ...failure } : step));
      done = result.done;
      if (done.length) break;
    }
    if (!done.length) return false;
    const names = new Set(done.map((step) => `${step.heading}\n${step.sql}`));
    pending = pending.filter((step) => !names.has(`${step.heading}\n${step.sql}`));
    steps.push(...done);
    return true;
  };
  const complete = () => {
    refused = [];
    // Revoking a right on a table also takes it from its columns, so columns come last.
    for (const [part, column] of [["owner", false], ["grants", false], ["grants", true]]) {
      const { done, failed } = apply(from, missingSteps(from, to, part).filter((step) => step.heading.startsWith("-- column ") === column));
      steps.push(...done);
      refused.push(...failed);
    }
  };
  complete();
  for (;;) {
    if (attempt((step) => step.mode === "shared" && !step.losing && !step.late)) complete();
    else if (attempt((step) => step.mode !== "shared" && !step.losing, true)) continue;
    else if (attempt((step) => !step.losing)) complete();
    else if (attempt((step) => step.losing)) complete();
    else break;
  }
  return { steps, failed: [...pending, ...refused] };
}

/** Migrations sign in as the migration role, so each step names the role it needs. */
function render(steps) {
  let sql = "";
  let open = null;
  let role = migrator;
  const close = () => { if (open) sql += "COMMIT;\n"; open = null; };
  for (const step of steps) {
    if (step.error) step.as = role;
    if (step.error && open) { /* Stays where it is, as a comment. */ } else if (step.mode === "none" || step.mode === "own" || open !== "shared") {
      close();
      if (step.mode !== "none") { sql += "BEGIN;\n"; open = step.mode; }
      role = migrator;
      if (step.mode === "none") sql += step.as === migrator ? "" : `SET ROLE ${step.as};\n`;
    }
    if (step.mode !== "none" && role !== step.as) {
      sql += step.as === migrator ? "RESET ROLE;\n" : `SET LOCAL ROLE ${step.as};\n`;
      role = step.as;
    }
    if (step.error) {
      const lines = [`FINISH BY HAND: ${step.heading.slice(3)}`, ...step.error.trim().split("\n"), ...step.hazards, ...step.sql.split("\n")];
      sql += `${lines.map((line) => `-- ${line}`).join("\n")}\n`;
      continue;
    }
    sql += `${step.heading}\n${step.hazards.map((hazard) => `-- ${hazard}\n`).join("")}${step.sql}\n`;
    if (step.mode === "none" && step.as !== migrator) sql += "RESET ROLE;\n";
  }
  close();
  return sql;
}

/** What cannot share a transaction, such as building an index without blocking writes,
 * becomes a Sqitch change of its own, which can run again if it fails. */
function units(steps) {
  const result = [];
  for (const step of steps) {
    if (step.mode === "shared" && result.at(-1)?.[0].mode === "shared") result.at(-1).push(step);
    else result.push([step]);
  }
  return result;
}

function verification(from, to) {
  const target = facts(to);
  const lines = new Set();
  const literal = (name) => `'${name.replace(/'/g, "''")}'`;
  for (const d of compare(from, to)) {
    if (d.to === undefined) continue;
    if (d.kind === "column") {
      const [, relation, column] = d.object.match(columnName);
      if (target.get(`relation ${relation}: kind`).value !== "c") lines.add(`SELECT ${column} FROM ${relation} WHERE false;`);
    } else if (d.kind === "function") lines.add(`SELECT ${literal(d.object)}::regprocedure;`);
    else if (d.kind === "relation") lines.add(`SELECT ${literal(d.object)}::regclass;`);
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
  const losing = [...steps, ...failed].filter((step) => step.losing);
  if (losing.length && process.env.DROP !== "yes") {
    fail(`This would delete or change existing data:\n${losing.map((step) => `  ${step.heading.slice(3)}: ` +
      `${step.hazards.find((hazard) => /deletes|round/.test(hazard)).replace("hazard: ", "")}`).join("\n")}\n` +
      "If a column was renamed, add RENAME=schema.table.old:new. If the loss is intended, add DROP=yes. Nothing was written.");
  }
  const firstLoss = steps.findIndex((step) => step.losing);
  if (firstLoss >= 0 && steps.slice(firstLoss).some((step) => step.mode !== "shared")) {
    fail("This loses data and then does something that can still fail. Make two migrations: first add what is new, then remove what is old. Nothing was written.");
  }

  // Replay each part, and write an undo script that provably leads back to where it began.
  const parts = units(steps);
  if (failed.length) {
    if (parts.at(-1)?.[0].mode !== "shared") parts.push([]);
    parts.at(-1).push(...failed);
  }
  if (!parts.length) parts.push([]);
  const problems = [];
  const written = [];
  let previous = changes.at(-1);
  const state = create("state", `TEMPLATE ${old} OWNER ${migrator}`);
  const git = (key, fallback) => {
    try { return execFileSync("git", ["config", key], { encoding: "utf8" }).trim() || fallback; } catch { return fallback; }
  };
  const planner = `${git("user.name", "Developer")} <${git("user.email", "developer@example.invalid")}>`;
  parts.forEach((part, index) => {
    const change = index ? `${name}_${index + 1}` : name;
    const start = create("start", `TEMPLATE ${state} OWNER ${migrator}`);
    const deploy = render(part) || "BEGIN;\nCOMMIT;\n";
    // The scripts themselves run here, signed in the way Sqitch does.
    const deployed = psql(state, deploy, { role: migrator, allowFailure: true });
    if (deployed.status !== 0) problems.push(`Finish database/deploy/${change}.sql by hand: ${deployed.stderr.trim()}`);
    const back = create("back", `TEMPLATE ${state} OWNER ${migrator}`);
    const undo = generate(back, start, index ? [] : renamesBack);
    const revert = render([...undo.steps, ...undo.failed]) || "BEGIN;\nCOMMIT;\n";
    const undone = create("undone", `TEMPLATE ${state} OWNER ${migrator}`);
    const reverted = psql(undone, revert, { role: migrator, allowFailure: true });
    // PostgreSQL cannot make a checked constraint unchecked again. That is no loss.
    const left = compare(undone, start).filter((d) => !(d.kind === "constraint" &&
      (d.to === `${d.from} NOT VALID` || (d.from === undefined && /^NOT NULL .* NOT VALID$/.test(d.to)))));
    if (reverted.status !== 0 || left.length) {
      problems.push(`Finish database/revert/${change}.sql by hand.\n${reverted.status ? `${reverted.stderr.trim()}\n` : ""}${describe(left, "after the revert", "before the change")}`);
    }
    const verify = verification(start, state);
    const verified = psql(state, verify, { role: migrator, allowFailure: true });
    if (verified.status !== 0) problems.push(`Finish database/verify/${change}.sql by hand: ${verified.stderr.trim()}`);
    const time = new Date().toISOString().replace(/\.\d+Z$/, "Z");
    written.push({ change, deploy, revert, verify, line: `${change} [${previous}] ${time} ${planner} # ${name.replace(/_/g, " ")}\n` });
    previous = change;
  });
  const left = compare(state, files);
  if (left.length || failed.length) {
    problems.unshift(`Finish database/deploy/${previous}.sql by hand.\n${failed.map((step) => `  ${step.heading.slice(3)}: ${(step.error ?? "").trim().split("\n")[0]}\n`).join("")}` +
      describe(left, "after the migration", "in the files"));
  }
  for (const file of written) {
    for (const kind of ["deploy", "revert", "verify"]) writeFileSync(`database/${kind}/${file.change}.sql`, file[kind]);
    appendFileSync(planFile, file.line);
    console.log(`Wrote database/{deploy,revert,verify}/${file.change}.sql`);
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
