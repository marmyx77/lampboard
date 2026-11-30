// A commit as the watch sees it: the declarations, cases and texts of any file of it.
import { around, declarations, parse } from "./declarations.mjs";
import { testCases } from "./cases.mjs";
import { paragraphs, pieceHashes, sections, textHash } from "./parts.mjs";
import { canonical, digest } from "./canon.mjs";

const CODE = /\.(tsx?|mjs|cjs|js|mts|cts)$/;
const TEST = /\.(test|spec)\.(tsx?|mjs|cjs|js|mts)$/;
const GENERATED = /(^|\/)(dist|build|generated|__generated__|node_modules|vendor)\/|\.gen(erated)?\.|\.d\.ts$|(^|\/)(migrations|drizzle)\/.*\.(sql|json)$/;

export const isCode = (path) => CODE.test(path);
export const isTest = (path) => TEST.test(path);
export const isGenerated = (path, text = "") => GENERATED.test(path) || /^(\/\/|\/\*)[^\n]{0,80}(@generated|auto-?generated|do not edit)/i.test(text);

export const isType = (d) => d.kind === "InterfaceDeclaration" || d.kind === "TypeAliasDeclaration" || d.kind === "PropertySignature" || d.kind === "MethodSignature";

// One file, read once for each distinct content, whatever commit it is met in.
class FileView {
  constructor(ts, path, text) {
    this.ts = ts; this.path = path; this.text = text;
    this.source = isCode(path) ? parse(ts, path, text) : null;
    this.unreadable = this.source ? this.source.parseDiagnostics.length : 0;
  }
  get declarations() {
    this._declarations ??= this.source ? declarations(this.ts, this.source) : /\.mdx?$/.test(this.path) ? sections(this.text) : [];
    return this._declarations;
  }
  get cases() { this._cases ??= this.source ? testCases(this.ts, this.source) : []; return this._cases; }
  get whole() { return textHash(this.text); }
  get pieces() { this._pieces ??= new Set(paragraphs(this.text).map((p) => p.hash)); return this._pieces; }
  named(path) { this._named ??= groupBy(this.declarations, (d) => d.path); return this._named.get(path) ?? []; }
  titled(title) { this._titled ??= groupBy(this.cases, (c) => c.title); return this._titled.get(title) ?? []; }
  partsOf(d) { d._pieces ??= pieceHashes(this.ts, d.node); return d._pieces; }
  around(line) { return around(this.declarations, line); }

  // What a test file holds outside its cases: the helpers and the fixtures the cases
  // lean on, and the hooks that run around them.
  get setup() {
    if (this._setup !== undefined) return this._setup;
    const cases = new Set(this.cases.map((c) => c.node));
    const out = [];
    const walk = (n) => {
      if (cases.has(n)) return;
      if (n.statements) { for (const s of n.statements) walk(s); return; }
      if ([...cases].some((c) => c.pos >= n.pos && c.end <= n.end)) this.ts.forEachChild(n, walk);
      else if (!this.ts.isImportDeclaration(n) && n.kind !== this.ts.SyntaxKind.EndOfFileToken) out.push(canonical(this.ts, n));
    };
    walk(this.source);
    this._setup = digest(out.sort().join("\n"));
    return this._setup;
  }

  // The private helpers of the same file a declaration leans on, however far.
  reach(d) {
    if (d._reach) return d._reach;
    const top = new Map();
    for (const o of this.declarations) if (o.depth === 1 && !o.exported && !isType(o)) top.set(o.path, o);
    const seen = new Set();
    const visit = (node) => {
      const look = (n) => {
        if (this.ts.isIdentifier(n) && top.has(n.text) && !seen.has(n.text) && !d.path.startsWith(n.text)) {
          seen.add(n.text);
          visit(top.get(n.text).node);
        }
        this.ts.forEachChild(n, look);
      };
      this.ts.forEachChild(node, look);
    };
    if (d.node) visit(d.node);
    d._reach = new Map([...seen].map((name) => [name, top.get(name).hash]));
    return d._reach;
  }
}

function groupBy(list, key) {
  const map = new Map();
  for (const x of list) { const k = key(x); if (!map.has(k)) map.set(k, []); map.get(k).push(x); }
  return map;
}

export class Reader {
  #views = new Map();
  #held = 0;
  // A syntax tree is some thirty times its text: what is held is counted in text.
  constructor(ts, mirror, keep = 30e6) { this.ts = ts; this.mirror = mirror; this.keep = keep; }

  view(commit, path) {
    const blob = this.mirror.blob(commit, path);
    if (!blob) return null;
    const key = `${blob} ${path}`;
    let view = this.#views.get(key);
    if (view) this.#views.delete(key);
    else { view = new FileView(this.ts, path, this.mirror.text(commit, path)); this.#held += view.text.length; }
    this.#views.set(key, view);
    while (this.#held > this.keep && this.#views.size > 2) {
      const [old, gone] = this.#views.entries().next().value;
      this.#views.delete(old);
      this.#held -= gone.text.length;
    }
    return view;
  }
}
