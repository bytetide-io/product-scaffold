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

/**
 * @param {{id: string, href: string, title: string, lines: string[], kind: string}[]} boxes
 * @param {{from: string, to: string, label?: string, kind: string}[]} arrows
 */
export function draw(boxes, arrows, { label, selected, scale }) {
  // An arrow back to its own box becomes a line in it, which stays readable with several.
  boxes = boxes.map((box) => ({ ...box, lines: [...box.lines, ...arrows.filter((a) => a.from === box.id && a.to === box.id).map((a) => `↻ ${a.label ?? "points to itself"}`)] }));
  arrows = arrows.filter((a) => a.from !== a.to);
  const graph = new dagre.graphlib.Graph({ multigraph: true });
  graph.setGraph({ rankdir: "LR", nodesep: 28, ranksep: 70, marginx: 16, marginy: 16 });
  for (const box of boxes) {
    const widest = Math.max(width(box.title, true), ...box.lines.map((l) => width(l)));
    graph.setNode(box.id, { width: widest + PAD * 2, height: LINE * (box.lines.length + 1) + PAD });
  }
  arrows.forEach((arrow, i) => {
    const size = arrow.label ? { width: width(arrow.label) + 12, height: LINE } : { width: 0, height: 0 };
    graph.setEdge(arrow.from, arrow.to, { ...size, labelpos: "c" }, String(i));
  });
  dagre.layout(graph);

  const total = graph.graph();
  const image = svg("svg", {
    viewBox: `0 0 ${total.width} ${total.height}`, width: total.width * scale, height: total.height * scale,
    role: "group", "aria-label": label,
  });
  image.append(svg("defs", {}, svg("marker", {
    id: "tip", viewBox: "0 0 10 10", refX: 9, refY: 5, markerWidth: 9, markerHeight: 9, markerUnits: "userSpaceOnUse", orient: "auto-start-reverse",
  }, svg("path", { d: "M0 0 10 5 0 10z" }))));

  arrows.forEach((arrow, i) => {
    const edge = graph.edge(arrow.from, arrow.to, String(i));
    const near = arrow.from === selected || arrow.to === selected;
    const line = svg("path", {
      d: "M" + edge.points.map((p) => `${p.x} ${p.y}`).join("L"),
      class: `arrow ${arrow.kind}${near ? " near" : ""}`, "marker-end": "url(#tip)",
    });
    image.append(line);
    if (arrow.label) image.append(svg("text", { x: edge.x, y: edge.y + 5, class: "event", "text-anchor": "middle" }, arrow.label));
  });
  for (const box of boxes) {
    const at = graph.node(box.id);
    const left = at.x - at.width / 2;
    const top = at.y - at.height / 2;
    const link = svg("a", { href: box.href, class: `box ${box.kind}` });
    if (box.id === selected) link.setAttribute("aria-current", "true");
    link.append(
      svg("rect", { x: left, y: top, width: at.width, height: at.height, rx: 8 }),
      svg("text", { x: left + PAD, y: top + LINE, class: "title" }, box.title),
      // The space keeps the lines apart when a screen reader reads the link.
      ...box.lines.flatMap((text, i) => [" ", svg("text", { x: left + PAD, y: top + LINE * (i + 2) }, text)]),
    );
    image.append(link);
  }
  return { image, width: total.width, height: total.height };
}
