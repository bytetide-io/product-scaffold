import { draw } from "./draw.js";

const $ = (id) => document.getElementById(id);
const hiddenByDefault = ["fsm", "observability"];
let data;
let hidden = new Set(hiddenByDefault);
let allColumns = false;
let scale = null; // null fits the diagram to the space available.
let view = "database";
let lastChart;

/** Every string reaches the page as text, never as markup. */
function h(tag, props = {}, ...children) {
  const node = document.createElement(tag);
  for (const [key, value] of Object.entries(props)) {
    if (key.startsWith("on")) node.addEventListener(key.slice(2), value);
    else if (value === true) node.setAttribute(key, "");
    else if (value !== false && value != null) node.setAttribute(key, value);
  }
  node.append(...children.flat().filter((c) => c != null && c !== false));
  return node;
}

const href = (kind, id) => `#/${kind}/${encodeURIComponent(id)}`;
const relation = (id) => data.relations.find((r) => r.id === id);
const command = (id) => data.functions.find((f) => f.id === id);
const chart = (id) => data.charts.find((c) => c.id === id);
function linkTo(id) {
  if (relation(id)) return h("a", { href: href("relation", id) }, id);
  if (command(id)) return h("a", { href: href("function", id) }, id);
  return id;
}
const roleLink = (name) => (data.roles.some((r) => r.name === name) ? h("a", { href: href("role", name) }, name) : name);
const joined = (nodes) => nodes.flatMap((node, i) => (i ? [", ", node] : [node]));
const list = (items, empty) => (items.length ? h("ul", {}, items.map((item) => h("li", {}, item))) : h("p", { class: "quiet" }, empty));
const section = (title, ...content) => [h("h3", {}, title), ...content];
const inferred = (source) => (source === "inferred" ? h("span", { class: "badge", title: "Read from the function's text. PostgreSQL does not record this." }, "inferred") : null);
const describe = (item) => (item.description ? h("p", {}, item.description) : h("p", { class: "quiet" }, "No description. Add one with COMMENT ON."));
const definition = (sql) => sql && h("details", {}, h("summary", {}, "SQL definition"), h("pre", { tabindex: "0" }, sql));
const uses = (id) => data.uses.filter((u) => u.from === id).map((u) => h("span", {}, linkTo(u.to), " ", inferred(u.source)));
const usedBy = (id) => data.uses.filter((u) => u.to === id).map((u) => h("span", {}, linkTo(u.from), " ", inferred(u.source)));

function relationDetails(r) {
  const keys = data.foreign_keys.filter((k) => k.from === r.id);
  const incoming = data.foreign_keys.filter((k) => k.to === r.id);
  const charts = data.charts.filter((c) => c.tables.includes(r.id));
  const security = { forced: "Row-level security is forced, also for the owner.", enabled: "Row-level security is on, but not for the owner.", off: "No row-level security." }[r.row_security];
  return [
    h("h2", {}, r.id),
    h("p", { class: "quiet" }, `${r.kind}, owned by `, roleLink(r.owner)),
    describe(r),
    charts.length ? section("Statechart", list(charts.map((c) => h("a", { href: href("chart", c.id) }, `${c.name} ${c.version}`)))) : null,
    section("Columns", h("div", { class: "scroll", tabindex: "0", role: "region", "aria-label": "Columns" }, h("table", {},
      h("thead", {}, h("tr", {}, h("th", { scope: "col" }, "Name"), h("th", { scope: "col" }, "Type"), h("th", { scope: "col" }, "Notes"))),
      h("tbody", {}, r.columns.map((c) => h("tr", {}, h("th", { scope: "row" }, c.name), h("td", {}, c.type),
        h("td", {}, [c.key && "primary key", c.required && !c.key && r.kind === "table" && "required", c.generated && "generated", c.description].filter(Boolean).join(", ")))))))),
    keys.length ? section("Points to", list(keys.map((k) => h("span", {}, linkTo(k.to), ` through ${k.columns.join(", ")}`)))) : null,
    incoming.length ? section("Pointed to by", list(incoming.map((k) => h("span", {}, linkTo(k.from), ` through ${k.columns.join(", ")}`)))) : null,
    section("Who has access",
      r.runs_as && h("p", {}, r.runs_as === "caller" ? "Checks the caller's own access to the tables behind it." : h("span", {}, "Reads its tables with the access of ", roleLink(r.runs_as), ".")),
      security && h("p", {}, security),
      list(r.grants.map((g) => h("span", {}, roleLink(g.role), `: ${g.privilege}`, g.columns ? ` (${g.columns.join(", ")})` : "")), "Only the owner.")),
    r.policies.length ? section("Which rows", list(r.policies.map((p) => h("span", {}, `${p.effect} ${p.command} to `, joined(p.roles.map(roleLink)),
      p.using && [" where ", h("code", {}, p.using)], p.check && [" checking ", h("code", {}, p.check)])))) : null,
    section(r.kind === "table" ? "Triggers run" : "Uses", list(uses(r.id), "Nothing.")),
    section("Used by", list(usedBy(r.id), "Nothing found.")),
    definition(r.definition),
  ];
}

function functionDetails(f) {
  const charts = data.charts.filter((c) => c.commands.includes(f.id));
  return [
    h("h2", {}, f.id),
    h("p", { class: "quiet" }, f.schema === "api" ? "API command" : "internal function", `, returns ${f.returns}`),
    describe(f),
    section("Who can call it", list(f.callable_by.map(roleLink), "Only the owner."),
      h("p", {}, "Runs with the access of ", f.runs_as === "caller" ? "the caller" : roleLink(f.runs_as), ".")),
    charts.length ? section("Sends events to", list(charts.map((c) => h("span", {}, h("a", { href: href("chart", c.id) }, `${c.name} ${c.version}`), " ", inferred("inferred"))))) : null,
    section("Uses", list(uses(f.id), "Nothing found.")),
    section("Used by", list(usedBy(f.id), "Nothing found in the database.")),
    definition(f.definition),
  ];
}

function roleDetails(r) {
  const calls = data.functions.filter((f) => f.callable_by.includes(r.name) || f.callable_by.includes("PUBLIC"));
  const grants = data.relations.flatMap((rel) => rel.grants.filter((g) => [r.name, "PUBLIC"].includes(g.role)).map((g) => ({ rel, g })));
  const owned = [...data.relations, ...data.functions].filter((x) => x.owner === r.name && x.schema !== "fsm");
  const reachable = (schema) => (r.schemas.includes(schema) ? null : h("span", { class: "quiet" }, ` (cannot open schema ${schema} itself)`));
  const members = data.roles.filter((x) => x.can_become.includes(r.name));
  return [
    h("h2", {}, r.name),
    h("p", { class: "quiet" }, r.login ? "role that can sign in" : "role that cannot sign in by itself"),
    r.can_become.length ? section("Can become", list(r.can_become.map(roleLink))) : null,
    members.length ? section("Can be taken on by", list(members.map((x) => roleLink(x.name)))) : null,
    section("Can call", list(calls.map((f) => h("span", {}, linkTo(f.id), reachable(f.schema))), "Nothing granted.")),
    section("Can read or change", list(grants.map(({ rel, g }) => h("span", {}, linkTo(rel.id), `: ${g.privilege}`, g.columns ? ` (${g.columns.join(", ")})` : "", reachable(rel.schema))), "Nothing granted.")),
    owned.length ? section("Owns", list(owned.map((x) => linkTo(x.id)))) : null,
  ];
}

// The engine sends done.state.X itself when a substate of X reaches a final state.
const eventName = (event) => (event.startsWith("done.state.") ? "when finished" : event);

function chartDetails(c, stateId) {
  const state = c.states.find((s) => s.id === stateId);
  const around = [];
  for (let at = state?.parent; at; at = c.states.find((s) => s.id === at).parent) around.push(at);
  const inside = c.states.filter((s) => state && s.parent === state.id);
  const stateLink = (name) => h("a", { href: `${href("chart", c.id)}/${encodeURIComponent(name)}` }, name);
  const versions = data.charts.filter((x) => x.name === c.name && x.id !== c.id);
  const events = c.transitions.filter((t) => !state || t.from === state.id);
  return [
    h("h2", {}, state ? `${c.name}: ${state.id}` : `${c.name} ${c.version}`),
    state && h("p", {}, h("a", { href: href("chart", c.id) }, `All of ${c.name} ${c.version}`)),
    !c.deployed && h("p", {}, h("span", { class: "badge" }, "not deployed"), " This version only exists as a file in charts/."),
    state && h("p", {}, [state.initial && "Items start here.", state.final && (state.parent ? `Final: finishes ${state.parent}.` : "Final: nothing leaves this state.")].filter(Boolean).join(" ")),
    state && c.deployed && h("p", {}, `${state.items} ${state.items === 1 ? "item is" : "items are"} here now.`),
    around.length ? section("Inside", list(around.map(stateLink))) : null,
    inside.length ? section("Substates", list(inside.map((s) => stateLink(s.id)))) : null,
    section("Accepted events", list([
      ...events.map((t) => `${state ? "" : `${t.from}: `}${eventName(t.event)}, then ${t.to}`),
      ...around.flatMap((outer) => c.transitions.filter((t) => t.from === outer && !t.event.startsWith("done."))
        .map((t) => h("span", {}, `${t.event}, then ${t.to} (from `, stateLink(outer), ")"))),
    ], "None.")),
    section("Commands that send events", list(c.commands.map((id) => h("span", {}, linkTo(id), " ", inferred("inferred"), ", callable by ",
      joined(command(id).callable_by.map(roleLink)))), "None found.")),
    section("Tables that follow it", list(c.tables.map(linkTo), "None found. A table is linked when a foreign key fixes its chart name.")),
    versions.length ? section("Other versions", list(versions.map((x) => h("a", { href: href("chart", x.id) }, x.version)))) : null,
  ];
}

function databaseDiagram(selected) {
  const shown = data.relations.filter((r) => !hidden.has(r.schema));
  const ids = new Set(shown.map((r) => r.id));
  const boxes = shown.map((r) => {
    const linked = new Set(data.foreign_keys.filter((k) => k.from === r.id).flatMap((k) => k.columns));
    const columns = r.columns.filter((c) => allColumns || (r.kind === "table" && (c.key || linked.has(c.name))));
    return { id: r.id, href: href("relation", r.id), title: r.id, kind: r.kind === "table" ? "table" : "view", lines: columns.map((c) => `${c.name} ${c.type}`) };
  });
  const between = (a) => ids.has(a.from) && ids.has(a.to);
  const arrows = [
    ...data.foreign_keys.filter(between).map((k) => ({ from: k.from, to: k.to, kind: "key" })),
    ...data.uses.filter((u) => between(u)).map((u) => ({ from: u.from, to: u.to, kind: "reads" })),
  ];
  return { boxes, arrows, label: "Tables, views and how they connect", selected };
}

function chartDiagram(c, stateId) {
  const boxes = c.states.map((s) => ({
    id: s.id, parent: s.parent, href: `${href("chart", c.id)}/${encodeURIComponent(s.id)}`, title: s.id, kind: `state${s.final ? " final" : ""}`,
    lines: [[s.initial && "start", s.final && "final"].filter(Boolean).join(", "), s.items == null ? "" : `${s.items} now`].filter(Boolean),
  }));
  const arrows = c.transitions.map((t) => ({ from: t.from, to: t.to, label: eventName(t.event), kind: "moves" }));
  return { boxes, arrows, label: `Statechart ${c.name} ${c.version}`, selected: stateId };
}

function tools(isDatabase, current) {
  const zoom = (factor) => () => { scale = Math.min(3, Math.max(0.2, actual * factor)); render(); };
  const check = (text, checked, change) => h("label", {}, h("input", { type: "checkbox", checked, onchange: change }), text);
  const schemas = [...new Set(data.relations.map((r) => r.schema))].sort();
  return [
    ...(isDatabase
      ? [h("fieldset", {}, h("legend", {}, "Schemas"), schemas.map((s) => check(s, !hidden.has(s), (e) => { if (e.target.checked) hidden.delete(s); else hidden.add(s); render(); }))),
        check("All columns", allColumns, (e) => { allColumns = e.target.checked; render(); })]
      : [h("label", {}, "Statechart ", h("select", { onchange: (e) => { location.hash = href("chart", e.target.value); } },
        data.charts.map((c) => h("option", { value: c.id, selected: c.id === current }, `${c.name} ${c.version}${c.deployed ? "" : " (not deployed)"}`))))]),
    h("span", { class: "zoom" }, h("button", { type: "button", "aria-label": "Zoom out", onclick: zoom(1 / 1.25) }, "−"),
      h("button", { type: "button", onclick: () => { scale = null; render(); } }, "Fit"),
      h("button", { type: "button", "aria-label": "Zoom in", onclick: zoom(1.25) }, "+")),
  ];
}

function index() {
  const query = $("search").value.trim().toLowerCase();
  const group = (title, items) => {
    const found = items.filter((i) => i.text.toLowerCase().includes(query));
    return found.length ? [h("h2", {}, title), h("ul", {}, found.map((i) => h("li", {}, h("a", { href: i.href, "aria-current": i.href === location.hash ? "page" : null }, i.text))))] : [];
  };
  const own = data.relations.filter((r) => query || !hidden.has(r.schema));
  const entry = (r) => ({ text: r.id, href: href("relation", r.id) });
  // Arguments only matter in the list when two functions share a name.
  const named = (f) => ({ text: data.functions.some((x) => x !== f && x.qualified === f.qualified) ? f.id : f.qualified, href: href("function", f.id) });
  const found = [
    ...group("Statecharts", data.charts.map((c) => ({ text: `${c.name} ${c.version}`, href: href("chart", c.id) }))),
    ...group("Tables", own.filter((r) => r.kind === "table").map(entry)),
    ...group("Views", own.filter((r) => r.kind !== "table").map(entry)),
    ...group("API commands", data.functions.filter((f) => f.schema === "api").map(named)),
    ...group("Internal functions", data.functions.filter((f) => f.schema !== "api").map(named)),
    ...group("Roles", data.roles.map((r) => ({ text: r.name, href: href("role", r.name) }))),
  ];
  $("results").replaceChildren(...(found.length ? found : [h("p", { class: "quiet" }, "Nothing matches.")]));
}

let actual = 1;
function render() {
  let parts;
  try {
    parts = location.hash.split("/").slice(1).map(decodeURIComponent);
  } catch {
    parts = [];
  }
  const [kind = "database", id, stateId] = parts;
  const item = { relation, function: command, chart, role: (name) => data.roles.find((r) => r.name === name) }[kind]?.(id);
  if (kind === "chart" || kind === "statecharts") view = "statecharts";
  if (kind === "relation" || kind === "database") view = "database";
  if (kind === "relation" && item) hidden.delete(item.schema);
  if (kind === "chart" && item) lastChart = item.id;
  const shownChart = chart(lastChart) ?? data.charts.at(-1);
  const isDatabase = view === "database";

  const missing = id && !item;
  const details = missing ? [h("h2", {}, "Not found"), h("p", {}, `${id} is not in this database.`)]
    : kind === "relation" ? relationDetails(item)
    : kind === "function" ? functionDetails(item)
    : kind === "role" ? roleDetails(item)
    : isDatabase || !shownChart ? [h("h2", {}, data.database), h("p", {}, "Choose a table, view, command or role to see what it is, who can reach it and what it connects to."),
      h("p", { class: "quiet" }, "Solid arrows are foreign keys. Dashed arrows show what a view reads.")]
    : chartDetails(shownChart, stateId);
  $("details").replaceChildren(...details.flat().filter(Boolean));

  const focused = document.activeElement?.closest?.("#diagram a")?.getAttribute("href");
  const picture = isDatabase ? databaseDiagram(kind === "relation" ? id : null) : shownChart && chartDiagram(shownChart, kind === "chart" ? stateId : null);
  $("tools").replaceChildren(...tools(isDatabase, shownChart?.id));
  const area = $("diagram");
  if (!picture?.boxes.length) {
    area.replaceChildren(h("p", { class: "quiet" }, isDatabase ? "No tables in the chosen schemas." : "No statecharts yet."));
  } else {
    let drawing = draw(picture.boxes, picture.arrows, { ...picture, scale: 1 });
    actual = scale ?? Math.min(1, (area.clientWidth - 8) / drawing.width, (area.clientHeight - 8) / drawing.height);
    drawing.image.setAttribute("width", drawing.width * actual);
    drawing.image.setAttribute("height", drawing.height * actual);
    area.replaceChildren(drawing.image);
    if (focused) [...area.querySelectorAll("a")].find((a) => a.getAttribute("href") === focused)?.focus();
  }
  for (const a of document.querySelectorAll("header a")) {
    if (a.getAttribute("href") === `#/${view}`) a.setAttribute("aria-current", "page");
    else a.removeAttribute("aria-current");
  }
  index();
}

async function load() {
  $("notice").textContent = data ? "" : "Reading the database…";
  try {
    const response = await fetch("data.json");
    if (!response.ok) throw new Error(await response.text());
    data = await response.json();
    $("notice").textContent = data.warnings.join("\n");
    render();
  } catch (error) {
    $("notice").textContent = error.message;
  }
}

addEventListener("hashchange", () => { if (data) { render(); $("details").scrollTop = 0; } });
addEventListener("resize", () => { if (data && scale === null) render(); });
$("search").addEventListener("input", () => { if (data) index(); });
$("reload").addEventListener("click", load);
await load();
