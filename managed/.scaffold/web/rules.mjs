// Frontend rules that no published plugin covers. Each message says what to do
// instead, because the message is often the only instruction an agent reads.
import path from "node:path";

const posix = (file) => file.split(path.sep).join("/");
const isSpec = (file) => /\.spec\.ts$/.test(file);

// Where a file sits: { layer: "features", feature: "approvals", rest: "queries" }.
function place(file) {
  const [layer, ...rest] = file.replace(/^src\//, "").replace(/\.tsx?$/, "").split("/");
  return layer === "features" ? { layer, feature: rest[0], rest: rest.slice(1).join("/") } : { layer, rest: rest.join("/") };
}

function importProblem(from, to, typeOnly) {
  if (!to.startsWith("src/")) {
    return isSpec(from) && to.startsWith("test/") ? null : "Product code imports only from src/.";
  }
  const a = place(from);
  const b = place(to);
  if (b.layer === "app" && a.layer !== "app") return "Nothing imports from app/. Move what you need to shared/.";
  if (b.layer === "features") {
    if (a.layer === "shared") return "shared/ cannot depend on a feature. Pass the value in, or move the code to the feature.";
    if (a.layer === "features" && a.feature !== b.feature) {
      return "Features do not import each other. Compose them in app/, or move code that both need to shared/.";
    }
  }
  const data = b.layer === "shared" && ["api/client", "api/generated"].includes(b.rest);
  if (data && !typeOnly && a.layer !== "shared" && !(a.layer === "features" && a.rest === "queries")) {
    return "Only a feature's queries.ts talks to the API. Export a query or mutation from there and use it here.";
  }
  return null;
}

const imports = {
  meta: { type: "problem", schema: [{ type: "object" }], messages: { boundary: "{{problem}}" } },
  create(context) {
    const from = posix(path.relative(context.cwd, context.filename));
    const packages = context.options[0]?.packages ?? [];
    function check(node, source, typeOnly = false) {
      const name = source?.value;
      if (typeof name !== "string") return;
      let problem;
      if (name.startsWith(".")) {
        const to = posix(path.relative(context.cwd, path.resolve(path.dirname(context.filename), name)));
        problem = importProblem(from, to, typeOnly);
      } else if (isSpec(from)) {
        problem = name === "@playwright/test" ? "Import test and expect from test/fixtures. They add the accessibility and error checks." : null;
      } else {
        const root = name.split("/").slice(0, name.startsWith("@") ? 2 : 1).join("/");
        problem = packages.includes(root) ? null : `${root} is not a runtime dependency in package.json.`;
      }
      if (problem) context.report({ node, messageId: "boundary", data: { problem } });
    }
    const typesOnly = (node) =>
      node.importKind === "type" || (node.specifiers.length > 0 && node.specifiers.every((item) => item.importKind === "type"));
    return {
      ImportDeclaration: (node) => check(node, node.source, typesOnly(node)),
      ExportNamedDeclaration: (node) => check(node, node.source, node.exportKind === "type"),
      ExportAllDeclaration: (node) => check(node, node.source),
      ImportExpression: (node) => check(node, node.source),
    };
  },
};

const fileNames = {
  meta: { type: "problem", schema: [], messages: { name: "{{problem}}" } },
  create(context) {
    const file = posix(path.relative(context.cwd, context.filename));
    const base = path.posix.basename(file);
    let problem;
    if (/^index\./.test(base)) problem = "No index files. Import from the file that defines the code, so a search finds it.";
    else if (!/^[a-z][a-z0-9]*(-[a-z0-9]+)*(\.(spec|d))?\.tsx?$/.test(base)) problem = "Name files in kebab-case, such as approval-list.tsx.";
    else if (!/^src\/(app\/|shared\/|features\/[a-z][a-z0-9-]*\/)/.test(file)) {
      problem = "Put source files in src/app, src/shared or src/features/<name>.";
    }
    return problem ? { Program: (node) => context.report({ node, messageId: "name", data: { problem } }) } : {};
  },
};

const textAttributes = new Set(["alt", "aria-label", "aria-description", "aria-roledescription", "aria-valuetext", "label", "placeholder", "title"]);
const translatedText = {
  meta: { type: "problem", schema: [], messages: { text: 'Put "{{text}}" in the feature\'s strings.ts and render it with t().' } },
  create(context) {
    const report = (node, text) => {
      if (/\p{L}/u.test(text)) context.report({ node, messageId: "text", data: { text: text.trim().slice(0, 40) } });
    };
    // Follows a value to the literals it can produce.
    function literals(node) {
      if (!node) return;
      if (node.type === "Literal" && typeof node.value === "string") report(node, node.value);
      if (node.type === "TemplateLiteral") for (const part of node.quasis) report(part, part.value.cooked);
      if (node.type === "JSXExpressionContainer") literals(node.expression);
      if (node.type === "ConditionalExpression") [node.consequent, node.alternate].forEach(literals);
      if (node.type === "LogicalExpression") [node.left, node.right].forEach(literals);
    }
    return {
      JSXText: (node) => report(node, node.value),
      "JSXElement > JSXExpressionContainer, JSXFragment > JSXExpressionContainer": literals,
      JSXAttribute(node) {
        if (textAttributes.has(node.name.name)) literals(node.value);
      },
    };
  },
};

// Comparing a workflow state in the browser copies a rule that SQL owns.
const serverDecides = {
  meta: {
    type: "problem",
    schema: [],
    messages: { state: "Do not decide from a workflow state here. Return the permitted events or a derived column from the api view and render that." },
  },
  create(context) {
    const isState = (node) => {
      const target = node.type === "ChainExpression" ? node.expression : node;
      if (target.type === "Identifier") return target.name === "state";
      return target.type === "MemberExpression" && (target.computed ? target.property.value : target.property.name) === "state";
    };
    const isText = (node) => node.type === "Literal" && typeof node.value === "string";
    return {
      BinaryExpression(node) {
        if (!/^[!=]==?$/.test(node.operator)) return;
        if ((isState(node.left) && isText(node.right)) || (isState(node.right) && isText(node.left))) context.report({ node, messageId: "state" });
      },
      SwitchStatement(node) {
        if (isState(node.discriminant)) context.report({ node: node.discriminant, messageId: "state" });
      },
      "CallExpression[callee.property.name='includes']"(node) {
        if (node.callee.object.type === "ArrayExpression" && node.arguments.some(isState)) context.report({ node, messageId: "state" });
      },
    };
  },
};

// TanStack Query calls mutationFn again on a retry. A key made inside it is new
// each time, so the database can no longer recognise the retry.
const stableRequestKey = {
  meta: {
    type: "problem",
    schema: [],
    messages: { key: "Create the request key where the user acts and pass it to mutate(). Inside mutationFn a retry gets a new key and can apply the command twice." },
  },
  create: (context) => ({
    "Property[key.name='mutationFn'] CallExpression[callee.property.name='randomUUID']": (node) => context.report({ node, messageId: "key" }),
  }),
};

export const rules = {
  "file-names": fileNames,
  imports,
  "server-decides": serverDecides,
  "stable-request-key": stableRequestKey,
  "translated-text": translatedText,
};
