// Local, read-only explorer of the development database. Run it with make explore.
import { execFile } from "node:child_process";
import { existsSync, readFileSync, readdirSync } from "node:fs";
import { createServer } from "node:http";
import { createRequire } from "node:module";
import path from "node:path";
import { fromFile, link } from "./model.mjs";

const here = import.meta.dirname;
const project = process.cwd();
const port = Number(process.env.EXPLORE_PORT || 4400);

function catalog() {
  return new Promise((resolve, reject) => {
    const command = ["compose", "--env-file", ".scaffold/images.env", "exec", "-T", "db",
      "psql", "-XqAt", "-v", "ON_ERROR_STOP=1", "-U", "postgres", "-d", "starter"];
    const child = execFile("docker", command, { maxBuffer: 256 * 1024 * 1024 }, (error, stdout, stderr) => {
      if (error) reject(new Error(`Could not read the database. Is it running? Try make up.\n${stderr.trim() || error.message}`));
      else resolve(JSON.parse(stdout));
    });
    child.stdin.on("error", () => {}); // The exit status above explains a closed pipe.
    child.stdin.end(readFileSync(path.join(here, "catalog.sql")));
  });
}

// Charts that exist as files but are not deployed yet still belong in the picture.
function chartFiles(warnings) {
  const parser = path.join(project, "tools/charts.cjs");
  if (!existsSync(parser) || !existsSync("charts")) return [];
  const parse = createRequire(import.meta.url)(parser);
  return readdirSync("charts").filter((f) => f.endsWith(".scxml")).sort().flatMap((file) => {
    try {
      const parsed = parse(readFileSync(path.join("charts", file), "utf8"));
      return [fromFile(parsed, file.slice(parsed.name.length + 1, -".scxml".length))];
    } catch (error) {
      warnings.push(`charts/${file}: ${error.message}`);
      return [];
    }
  });
}

async function read() {
  const warnings = [];
  return { ...link(await catalog(), chartFiles(warnings)), warnings };
}

const files = {
  "/": ["page/index.html", "text/html; charset=utf-8"],
  "/app.js": ["page/app.js", "text/javascript; charset=utf-8"],
  "/draw.js": ["page/draw.js", "text/javascript; charset=utf-8"],
  "/style.css": ["page/style.css", "text/css; charset=utf-8"],
  "/dagre.js": ["vendor/dagre/dagre.min.js", "text/javascript; charset=utf-8"],
};

if (process.argv.includes("--json")) {
  try {
    console.log(JSON.stringify(await read(), null, 2));
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
} else {
  const server = createServer(async (request, response) => {
    const send = (status, type, body) => {
      response.writeHead(status, {
        "Content-Type": type,
        "Cache-Control": "no-store",
        "Content-Security-Policy": "default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
        "X-Content-Type-Options": "nosniff",
      });
      response.end(body);
    };
    // Another website could point its own name at this port. Only answer to local names.
    if (![`localhost:${port}`, `127.0.0.1:${port}`].includes(request.headers.host)) return send(403, "text/plain", "Open the explorer on localhost.");
    if (request.method !== "GET") return send(405, "text/plain", "Read only.");
    const { pathname } = new URL(request.url, "http://localhost");
    if (pathname === "/data.json") {
      try {
        return send(200, "application/json", JSON.stringify(await read()));
      } catch (error) {
        return send(503, "text/plain; charset=utf-8", error.message);
      }
    }
    if (!Object.hasOwn(files, pathname)) return send(404, "text/plain", "Not found.");
    const [file, type] = files[pathname];
    return send(200, type, readFileSync(path.join(here, file)));
  });
  server.on("error", (error) => {
    console.error(error.code === "EADDRINUSE" ? `Port ${port} is taken. Choose another with EXPLORE_PORT=4401 make explore` : error.message);
    process.exit(1);
  });
  server.listen(port, "127.0.0.1", () => console.log(`Open http://localhost:${port} (Ctrl+C to stop)`));
  for (const signal of ["SIGINT", "SIGTERM"]) process.on(signal, () => process.exit(0));
}
