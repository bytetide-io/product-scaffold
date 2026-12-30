// Turns the raw catalog into linked data. Links PostgreSQL records are marked
// "recorded". Links read from the text of a function are marked "inferred":
// dynamic SQL and unqualified names can be missed.
const withoutComments = (sql) => sql.replace(/\/\*[\s\S]*?\*\/|--.*$/gm, " ");
const escape = (text) => text.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
const mentions = (sql, name, call = false) =>
  new RegExp(`(?<![\\w.$"])${escape(name)}(?![\\w$"])${call ? "\\s*\\(" : ""}`).test(sql);

function reach(start, next) {
  const seen = new Set([start]);
  for (const id of seen) for (const other of next(id)) seen.add(other);
  return seen;
}

/** @param {object} catalog Output of catalog.sql. @param {object[]} files Charts parsed from charts/*.scxml. */
export function link(catalog, files = []) {
  const uses = [];
  const sendsEvents = new Set();
  const add = (from, to, source) => {
    if (from !== to && !uses.some((u) => u.from === from && u.to === to)) uses.push({ from, to, source });
  };
  for (const relation of catalog.relations) for (const to of relation.uses) add(relation.id, to, "recorded");
  for (const relation of catalog.relations) for (const trigger of relation.triggers) add(relation.id, trigger.function, "recorded");
  for (const fn of catalog.functions) {
    const sql = withoutComments(fn.definition);
    for (const to of fn.uses) add(fn.id, to, "recorded");
    for (const relation of catalog.relations) if (mentions(sql, relation.id)) add(fn.id, relation.id, "inferred");
    for (const other of catalog.functions)
      if (other.qualified !== fn.qualified && mentions(sql, other.qualified, true)) add(fn.id, other.id, "inferred");
    if (mentions(sql, "fsm.notify_state_machine", true)) sendsEvents.add(fn.id);
  }

  // A table belongs to a chart when a foreign key pins its fixed chart name.
  const chartOf = new Map();
  for (const key of catalog.foreign_keys) {
    const column = { "fsm.statechart": "name", "workflow.state": "workflow" }[key.to];
    const fixedName = column && key.columns[key.references.indexOf(column)];
    if (!fixedName) continue;
    const table = catalog.relations.find((r) => r.id === key.from);
    const fixed = table.columns.find((c) => c.name === fixedName);
    const name = fixed.generated && /^'([^']+)'::text$/.exec(fixed.default ?? "")?.[1];
    if (name) chartOf.set(table.id, name);
  }
  // Recording an event in a table that follows workflow.transition moves the item it points to.
  const eventTables = new Set(catalog.foreign_keys.filter((k) => k.to === "workflow.transition").map((k) => k.from));
  const movedBy = (fn, tables) => catalog.foreign_keys.some((k) => eventTables.has(k.from) && tables.includes(k.to)
    && new RegExp(`insert\\s+into\\s+${escape(k.from)}(?![\\w$"])`, "i").test(withoutComments(fn.definition)));

  const same = (a) => (b) => a.name === b.name && a.version === b.version;
  const deployed = catalog.charts.map((chart) => nested(chart, files.find(same(chart))));
  const charts = [...deployed, ...files.filter((file) => !catalog.charts.some(same(file)))].map((chart) => {
    const tables = [...chartOf].filter(([, name]) => name === chart.name).map(([id]) => id);
    const movers = catalog.functions
      .filter((f) => movedBy(f, tables) || sendsEvents.has(f.id) && uses.some((u) => u.from === f.id && tables.includes(u.to)))
      .map((f) => f.id);
    const calls = (id) => uses.filter((u) => u.from === id && catalog.functions.some((f) => f.id === u.to)).map((u) => u.to);
    const commands = catalog.functions
      .filter((f) => f.schema === "api" && [...reach(f.id, calls)].some((id) => movers.includes(id)))
      .map((f) => f.id);
    return { id: `${chart.name}@${chart.version}`, ...chart, tables, commands };
  });
  return { ...catalog, uses, charts };
}

// The workflow schema holds only what an item can rest in, each with every state that holds
// then. The file it was generated from still shows the groups and the parallel parts.
function nested(chart, file) {
  if (!file || !chart.states.every((s) => s.active)) return chart;
  const within = (id) => chart.states.filter((s) => s.active.includes(id)).reduce((sum, s) => sum + s.items, 0);
  return { ...chart, states: file.states.map((s) => ({ ...s, items: within(s.id) })), transitions: file.transitions };
}

/** Shapes a chart from the project's own SCXML parser like a deployed one. */
export function fromFile(parsed, version) {
  return {
    name: parsed.name,
    version,
    deployed: false,
    states: [...parsed.states].map(([id, final]) => ({
      id, final, items: null,
      // Products update their own parser separately. An older one only knows flat charts.
      parent: parsed.parents?.get(id) ?? null,
      parallel: parsed.parallels?.has(id) ?? false,
      initial: parsed.initials?.has(id) ?? id === parsed.initial,
    })),
    transitions: parsed.edges.map((e) => ({ from: e.from, event: e.event, to: e.target })),
  };
}
