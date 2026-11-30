// Which of their changed and new cases can be run against our code, so that «we now
// differ» is a fact: a case that only calls functions, with no database, no clock of its
// own, no mocks, no processes, no page; whose functions the bench has beside ours.
import { posix } from "node:path";

const HARMLESS = /^(vitest|node:test|node:assert(\/strict)?|node:path|node:crypto|node:util|zod|@paperclipai\/(shared|adapter-utils)(\/.*)?|\.{1,2}\/.*)$/;
const IMPURE = [
  [/embedded-?postgres|drizzle|@paperclipai\/db/i, "a database"],
  [/supertest|express|node:http|undici/i, "HTTP"],
  [/react|testing-library|jsdom|\.tsx$|@tanstack/i, "a page"],
  [/node:(fs|fs\/promises|os|child_process|net|worker_threads|stream)/, "the disk or a process"],
];

export function judgeCase(reader, commit, path, title, map) {
  const view = reader.view(commit, path);
  const found = view?.titled(title)[0];
  if (!found) return { can: "not there" };
  const { ts } = reader;
  const imports = importsOf(ts, view.source);
  const why = impurity(ts, found.node, view, imports);
  const calls = [...calledBy(ts, view, found.node, imports, reader, commit, path)];
  if (why) return { can: "no", why, calls };
  if (!calls.length) return { can: "no", why: "calls nothing of theirs that is imported", calls };
  const pieces = [...new Set(calls.map((c) => map.pieces[c]?.piece).filter(Boolean))];
  return pieces.length ? { can: "bench", pieces, calls } : { can: "by hand", why: "pure, and the bench has none of its functions", calls };
}

function importsOf(ts, source) {
  const names = new Map();
  for (const s of source.statements) {
    if (!ts.isImportDeclaration(s)) continue;
    const from = s.moduleSpecifier.text;
    const add = (local, name) => names.set(local, { from, name });
    const c = s.importClause;
    if (c?.name) add(c.name.text, "default");
    if (c?.namedBindings && ts.isNamespaceImport(c.namedBindings)) add(c.namedBindings.name.text, "*");
    if (c?.namedBindings && ts.isNamedImports(c.namedBindings)) for (const e of c.namedBindings.elements) add(e.name.text, (e.propertyName ?? e.name).text);
  }
  return names;
}

// Only what the case reaches: its own body, and the helpers of the file it calls.
function reached(ts, view, node) {
  const top = new Map(view.declarations.filter((d) => d.depth === 1).map((d) => [d.path, d.node]));
  const seen = new Set(), nodes = [node];
  const visit = (n) => {
    if (ts.isIdentifier(n) && top.has(n.text) && !seen.has(n.text)) { seen.add(n.text); nodes.push(top.get(n.text)); visit(top.get(n.text)); }
    ts.forEachChild(n, visit);
  };
  visit(node);
  return nodes;
}

function identifiers(ts, nodes) {
  const found = new Set();
  const visit = (n) => { if (ts.isIdentifier(n)) found.add(n.text); ts.forEachChild(n, visit); };
  nodes.forEach(visit);
  return found;
}

function impurity(ts, node, view, imports) {
  const nodes = reached(ts, view, node);
  const used = identifiers(ts, nodes);
  if (used.has("vi") || used.has("jest")) return "mocks or a clock of its own";
  if (used.has("fetch")) return "HTTP";
  if (/\bvi\.mock\(/.test(view.text)) return "modules replaced in its file";
  for (const name of used) {
    const from = imports.get(name)?.from;
    if (!from || HARMLESS.test(from) && !IMPURE.some(([re]) => re.test(from))) continue;
    return IMPURE.find(([re]) => re.test(from))?.[1] ?? `imports ${from}`;
  }
  if (/\.tsx$/.test(view.path)) return "a page";
  const beforeEach = view.source.statements.some((s) => /^(beforeEach|beforeAll)\(/.test(s.getText(view.source).slice(0, 12)));
  return beforeEach ? "set up around each case" : null;
}

function* calledBy(ts, view, node, imports, reader, commit, path) {
  const used = identifiers(ts, reached(ts, view, node));
  const tree = reader.mirror.tree(commit);
  for (const name of used) {
    const i = imports.get(name);
    if (!i || !i.from.startsWith(".")) continue;
    const base = posix.normalize(posix.join(posix.dirname(path), i.from)).replace(/\.(js|mjs)$/, "");
    const file = [".ts", ".tsx", "/index.ts", ""].map((e) => base + e).find((p) => tree.has(p));
    if (file) yield `${file}#${i.name}`;
  }
}
