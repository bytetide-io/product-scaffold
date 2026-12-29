// Lays out boxes and arrows with dagre and draws them as SVG. Every box is a link.
const NS = "http://www.w3.org/2000/svg";
const LINE = 20;
const PAD = 12;

function svg(name, attributes = {}, ...children) {
  const node = document.createElementNS(NS, name);
  for (const [key, value] of Object.entries(attributes)) node.setAttribute(key, value);
  node.append(...children);
  return node;
}

const measure = document.createElement("canvas").getContext("2d");
function width(text, bold) {
  measure.font = `${bold ? "600 " : ""}14px system-ui, sans-serif`;
  return measure.measureText(text).width;
}

/** Places the boxes of one level. A box with children is first sized to hold their own drawing. */
function place(boxes, arrows, parent) {
  const level = boxes.filter((box) => box.parent === parent);
  // An arrow between levels is drawn between the boxes on this level that hold its ends.
  const holder = (id) => {
    for (let box = boxes.find((b) => b.id === id); box; box = boxes.find((b) => b.id === box.parent)) if (box.parent === parent) return box.id;
    return null;
  };
  const between = arrows.map((arrow) => ({ arrow, from: holder(arrow.from), to: holder(arrow.to) }))
    .filter(({ from, to }) => from && to && from !== to);
  const graph = new dagre.graphlib.Graph({ multigraph: true });
  graph.setGraph({ rankdir: "LR", nodesep: 28, ranksep: 70, marginx: 16, marginy: 16 });
  const inner = new Map();
  for (const box of level) {
    const size = {
      width: Math.max(width(box.title, true), ...box.lines.map((l) => width(l))) + PAD * 2,
      height: LINE * (box.lines.length + 1) + PAD,
    };
    if (boxes.some((b) => b.parent === box.id)) {
      const drawing = place(boxes, arrows, box.id);
      inner.set(box.id, { drawing, below: size.height });
      size.width = Math.max(size.width, drawing.width);
      size.height += drawing.height;
    }
    graph.setNode(box.id, size);
  }
  between.forEach(({ arrow, from, to }, i) => {
    const size = arrow.label ? { width: width(arrow.label) + 12, height: LINE } : { width: 0, height: 0 };
    graph.setEdge(from, to, { ...size, labelpos: "c" }, String(i));
  });
  dagre.layout(graph);

  const placed = { width: graph.graph().width, height: graph.graph().height, boxes: [], arrows: [] };
  between.forEach(({ arrow, from, to }, i) => {
    const { points, x, y } = graph.edge(from, to, String(i));
    placed.arrows.push({ ...arrow, points, x, y });
  });
  for (const box of level) {
    const at = graph.node(box.id);
    const left = at.x - at.width / 2;
    const top = at.y - at.height / 2;
    placed.boxes.push({ ...box, left, top, width: at.width, height: at.height });
    if (!inner.has(box.id)) continue;
    const { drawing, below } = inner.get(box.id);
    const dx = left + (at.width - drawing.width) / 2;
    const dy = top + below;
    placed.boxes.push(...drawing.boxes.map((b) => ({ ...b, left: b.left + dx, top: b.top + dy })));
    placed.arrows.push(...drawing.arrows.map((a) => ({ ...a, x: a.x + dx, y: a.y + dy, points: a.points.map((p) => ({ x: p.x + dx, y: p.y + dy })) })));
  }
  return placed;
}

/**
 * @param {{id: string, parent?: string, href: string, title: string, lines: string[], kind: string}[]} boxes
 * @param {{from: string, to: string, label?: string, kind: string}[]} arrows
 */
export function draw(boxes, arrows, { label, selected, scale }) {
  // An arrow back to its own box becomes a line in it, which stays readable with several.
  const own = (box) => arrows.filter((a) => a.from === box.id && a.to === box.id).map((a) => `↻ ${a.label ?? "points to itself"}`);
  const { width: total, height, ...placed } = place(boxes.map((box) => ({ ...box, parent: box.parent ?? null, lines: [...box.lines, ...own(box)] })), arrows, null);
  const image = svg("svg", { viewBox: `0 0 ${total} ${height}`, width: total * scale, height: height * scale, role: "group", "aria-label": label });
  image.append(svg("defs", {}, svg("marker", {
    id: "tip", viewBox: "0 0 10 10", refX: 9, refY: 5, markerWidth: 9, markerHeight: 9, markerUnits: "userSpaceOnUse", orient: "auto-start-reverse",
  }, svg("path", { d: "M0 0 10 5 0 10z" }))));

  // Outer boxes come first, so the boxes and arrows inside them stay visible.
  for (const { left, top, ...box } of placed.boxes) {
    const link = svg("a", { href: box.href, class: `box ${box.kind}` });
    if (box.id === selected) link.setAttribute("aria-current", "true");
    link.append(
      svg("rect", { x: left, y: top, width: box.width, height: box.height, rx: 8 }),
      svg("text", { x: left + PAD, y: top + LINE, class: "title" }, box.title),
      // The space keeps the lines apart when a screen reader reads the link.
      ...box.lines.flatMap((text, i) => [" ", svg("text", { x: left + PAD, y: top + LINE * (i + 2) }, text)]),
    );
    image.append(link);
  }
  for (const arrow of placed.arrows) {
    const near = arrow.from === selected || arrow.to === selected;
    image.append(svg("path", {
      d: "M" + arrow.points.map((p) => `${p.x} ${p.y}`).join("L"),
      class: `arrow ${arrow.kind}${near ? " near" : ""}`, "marker-end": "url(#tip)",
    }));
    if (arrow.label) image.append(svg("text", { x: arrow.x, y: arrow.y + 5, class: "event", "text-anchor": "middle" }, arrow.label));
  }
  return { image, width: total, height };
}
