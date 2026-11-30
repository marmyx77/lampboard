// What happened, between two commits, to what the register follows.
import { isCode, isGenerated, isTest, isType } from "./snapshot.mjs";
import { standing, strongest, TAKEN, unmask } from "./register.mjs";

// ── what is followed ────────────────────────────────────────────────────────────

// hooks: one per (path, declaration, part); cases: one per (file, title). Each with the
// rows it belongs to. `missing` is what the register names and the commit has not.
export function followed(register, reader, commit) {
  const tree = [...reader.mirror.tree(commit).keys()];
  const hooks = new Map(), cases = new Map(), missing = [];
  const pathOf = (p) => unmask(p, tree);
  for (const line of register.lines) {
    const stand = standing(line);
    for (const hook of line.theirs) {
      if (hook.gone) continue;
      const path = pathOf(hook.path);
      const view = path ? reader.view(commit, path) : null;
      const decl = view && hook.decl.includes("•••") ? unmask(hook.decl, view.declarations.map((d) => d.path)) : hook.decl;
      if (!view || !decl) { missing.push({ row: line.id, path: hook.path, name: hook.decl }); continue; }
      const key = `${path}#${decl}@${(hook.parts ?? []).join(",")}`;
      const known = hooks.get(key) ?? hooks.set(key, { path, decl, hash: hook.hash, parts: hook.parts, lines: hook.lines, rows: [], stands: [] }).get(key);
      known.rows.push(line.id); known.stands.push(stand);
    }
    for (const group of line.cases) {
      const path = pathOf(group.file);
      const view = path ? reader.view(commit, path) : null;
      for (const c of group.of) {
        if (c.gone) continue;
        const title = view && c.title.includes("•••") ? unmask(c.title, view.cases.map((x) => x.title)) : c.title;
        if (!view || !title) { missing.push({ row: line.id, path: group.file, name: c.title }); continue; }
        const key = `${path}#${title}`;
        const known = cases.get(key) ?? cases.set(key, { path, title, hash: c.hash, rows: [], stands: [], became: [] }).get(key);
        known.rows.push(line.id);
        known.became.push(c.became);
        known.stands.push(TAKEN.has(c.became) ? "taken" : c.became === "not-ported" || line.how === "not-taken" ? "refused" : "later");
      }
    }
  }
  return { hooks: [...hooks.values()], cases: [...cases.values()], missing };
}

// What is told and asks for no disposition: nothing that is done has changed.
export const QUIET = new Set(["moved only", "set up otherwise", "type changed"]);

// ── the comparison ──────────────────────────────────────────────────────────────

const CHANGED = { taken: "code changed", later: "later changed", refused: "refused changed" };
const EXPECTED = { taken: "expectation changed", later: "later changed", refused: "refused changed" };

export function compare(register, reader, from, to, options = {}) {
  const { mirror } = reader;
  const changes = options.changes ?? mirror.changes(from, to);
  mirror.load(from, changes.map((c) => c.from ?? c.path).filter(isCode));
  mirror.load(to, changes.map((c) => c.path).filter(isCode));
  const touched = new Set(changes.flatMap((c) => [c.path, c.from].filter(Boolean)));
  const renamed = new Map(changes.filter((c) => c.status === "R").map((c) => [c.from, c.path]));
  const follow = options.followed ?? followed(register, reader, from);
  const findings = [];
  const add = (f) => findings.push({ via: null, to: null, ...f, rows: [...new Set(f.rows)].sort() });
  const places = new Places(reader, from, to, changes);

  for (const hook of follow.hooks) {
    if (!touched.has(hook.path)) continue;
    const found = lookAtHook(hook, reader, from, to, renamed, places);
    if (found) add({ kind: "declaration", path: hook.path, name: hook.decl, lines: hook.lines ?? null, rows: hook.rows, stand: strongest(hook.stands), ...found });
  }
  for (const c of follow.cases) {
    if (!touched.has(c.path)) continue;
    const found = lookAtCase(c, reader, from, to, renamed, places);
    if (found) add({ kind: "case", path: c.path, name: c.title, rows: c.rows, stand: strongest(c.stands), ...found });
  }
  newThings(follow, reader, from, to, changes, renamed, findings, add);
  unreadable(follow, reader, to, touched, renamed, add);
  return dedupe(findings);
}

function lookAtHook(hook, reader, from, to, renamed, places) {
  const before = reader.view(from, hook.path);
  if (!before) return null;
  const stand = strongest(hook.stands);
  const home = renamed.get(hook.path) ?? hook.path;
  const after = reader.view(to, home);
  const moved = home !== hook.path ? { to: home } : {};
  if (hook.decl === "*") {
    if (!after) return { class: "gone" };
    if (hook.parts) return hook.parts.every((p) => after.pieces.has(p) || !before.pieces.has(p)) ? onlyMoved(moved) : { class: CHANGED[stand], ...moved };
    return before.whole === after.whole ? onlyMoved(moved) : { class: CHANGED[stand], ...moved };
  }
  const old = before.named(hook.decl);
  if (!old.length) return null;
  // The one the register hooked, when it is told apart by its hash; else all of that name.
  const own = old.filter((d) => d.hash === hook.hash);
  const was = own.length && !hook.parts ? own : old;
  const now = after?.named(hook.decl) ?? [];
  if (hook.parts) {
    if (!now.length) return elsewhere(hook, was, reader, places, stand);
    const pieces = new Set(now.flatMap((d) => [...after.partsOf(d)]));
    const had = new Set(was.flatMap((d) => [...before.partsOf(d)]));
    return hook.parts.every((p) => pieces.has(p) || !had.has(p)) ? onlyMoved(moved) : { class: CHANGED[stand], ...moved };
  }
  const gone = was.filter((d) => !now.some((n) => n.hash === d.hash));
  if (gone.length) {
    const fresh = now.filter((n) => !old.some((d) => d.hash === n.hash));
    if (fresh.length && gone.every(isType)) return { class: "type changed", ...moved };
    return fresh.length ? { class: CHANGED[stand], ...moved } : elsewhere(hook, gone, reader, places, stand);
  }
  const helper = stand === "refused" ? null : changedHelper(before, after, was[0], now.find((n) => n.hash === was[0].hash));
  return helper ? { class: CHANGED[stand], via: helper, ...moved } : onlyMoved(moved);
}

const onlyMoved = (moved) => (moved.to ? { class: "moved only", ...moved } : null);

function changedHelper(before, after, was, now) {
  const old = before.reach(was), fresh = after.reach(now);
  for (const [name, hash] of old) if (fresh.has(name) && fresh.get(name) !== hash) return name;
  return null;
}

function elsewhere(hook, gone, reader, places, stand) {
  const same = places.declaration(hook.path, gone);
  if (same) return same.exact ? { class: "moved only", to: same.to } : { class: CHANGED[stand], to: same.to };
  return { class: "gone" };
}

function lookAtCase(c, reader, from, to, renamed, places) {
  const before = reader.view(from, c.path);
  const old = before?.titled(c.title) ?? [];
  if (!old.length) return null;
  const home = renamed.get(c.path) ?? c.path;
  const moved = home !== c.path ? { to: home } : {};
  const now = reader.view(to, home)?.titled(c.title) ?? [];
  const stand = strongest(c.stands);
  const gone = old.filter((o) => !now.some((n) => n.hash === o.hash));
  if (!gone.length) return onlyMoved(moved);
  const fresh = now.filter((n) => !old.some((o) => o.hash === n.hash));
  if (fresh.length) {
    // The same is expected of it, called or set up in another way: said, and not asked about.
    if (gone.every((o) => o.asserts && fresh.some((n) => n.asserts === o.asserts))) return { class: "set up otherwise", ...moved };
    return { class: EXPECTED[stand], ...moved, ...rowsChanged(gone[0], fresh[0]) };
  }
  const place = places.testCase(c.path, gone[0]);
  if (place) return place.exact ? { class: "moved only", to: place.to } : { class: EXPECTED[stand], to: place.to };
  return { class: "gone" };
}

// Of a table written out in the file: which of its rows are new, changed or gone.
function rowsChanged(old, now) {
  if (!old.rows || !now.rows) return {};
  const was = new Map(old.rows.map((r) => [r.title, r.hash])), is = new Map(now.rows.map((r) => [r.title, r.hash]));
  const table = [...[...is].filter(([t, h]) => was.get(t) !== h).map(([t]) => `${was.has(t) ? "changed" : "new"}: ${t}`),
    ...[...was].filter(([t]) => !is.has(t)).map(([t]) => `gone: ${t}`)];
  return table.length ? { table } : {};
}

// A thing that moved and changed is looked for by its name, in the same part of the tree
// only: a `settle` of a page is not the `settle` of a service.
const near = (a, b) => {
  const x = a.split("/"), y = b.split("/"), parts = Math.min(x.length, y.length) > 3 ? 3 : 1;
  return x.slice(0, parts).join("/") === y.slice(0, parts).join("/") || x.slice(0, -1).join("/") === y.slice(0, -1).join("/");
};

// Where a thing that is not at home any more may have gone: the files this change touched.
class Places {
  constructor(reader, from, to, changes) {
    this.reader = reader; this.from = from; this.to = to;
    this.files = changes.filter((c) => c.status !== "D" && isCode(c.path)).map((c) => ({ path: c.path, before: c.status === "A" ? null : (c.from ?? c.path) }));
  }

  #fresh(kind) {
    const key = `_${kind}`;
    if (this[key]) return this[key];
    const list = [];
    for (const { path, before } of this.files) {
      if ((kind === "cases") !== isTest(path)) continue;
      const now = this.reader.view(this.to, path)?.[kind] ?? [];
      // By name first: what had a name before is not a newcomer, and hashing is dear.
      const old = new Map();
      for (const x of before ? this.reader.view(this.from, before)?.[kind] ?? [] : []) old.set(x.path ?? x.title, (old.get(x.path ?? x.title) ?? 0) + 1);
      // Kept light: where it is and how long, not its tree. A month touches ten thousand files.
      now.forEach((x, at) => {
        const left = old.get(x.path ?? x.title) ?? 0;
        if (left) { old.set(x.path ?? x.title, left - 1); return; }
        if (x.depth > 4) return;
        list.push({ path, at, name: x.path ?? x.title, last: x.path ? x.path.split(".").pop() : x.name, kind: x.kind ?? "case", depth: x.depth ?? 0, size: x.end - x.start });
      });
    }
    return (this[key] = list);
  }

  // Newcomers by kind and size, and by name: a move is looked for among those of about
  // the same size first, because each one compared has to be read whole.
  #index(kind) {
    const key = `_${kind}Index`;
    if (this[key]) return this[key];
    const bySize = new Map(), byName = new Map(), byFile = new Map();
    for (const f of this.#fresh(kind)) {
      const k = `${f.kind} ${f.size}`;
      if (!bySize.has(k)) bySize.set(k, []);
      bySize.get(k).push(f);
      if (!byName.has(f.last)) byName.set(f.last, []);
      byName.get(f.last).push(f);
      if (!byFile.has(f.path)) byFile.set(f.path, []);
      byFile.get(f.path).push(f);
    }
    return (this[key] = { bySize, byName, byFile });
  }

  // All the newcomers of a file are hashed when one is: a month has thousands of files,
  // and reading one again for each is most of the time.
  #hash(kind, f) {
    if (f.hash === undefined) {
      const items = this.reader.view(this.to, f.path)[kind];
      for (const g of this.#index(kind).byFile.get(f.path)) g.hash = items[g.at].hash;
    }
    return f.hash;
  }

  #exact(kind, gone) {
    const { bySize } = this.#index(kind);
    const size = gone.end - gone.start, room = 2 + Math.round(size / 10);
    for (let d = 0; d <= room; d += 1) {
      for (const n of d ? [size - d, size + d] : [size]) {
        const found = (bySize.get(`${gone.kind ?? "case"} ${n}`) ?? []).find((f) => this.#hash(kind, f) === gone.hash);
        if (found) return found;
      }
    }
    return null;
  }

  declaration(home, gone) {
    const last = gone[0].path.split(".").pop();
    const exact = gone[0].canon === undefined || gone[0].canon.length > 60 ? this.#exact("declarations", gone[0]) : null;
    if (exact) return { exact: true, to: `${exact.path}#${exact.name}` };
    const named = (this.#index("declarations").byName.get(last) ?? []).filter((f) => f.kind === gone[0].kind
      && (f.depth <= 2 || f.path === home) && last.length > 5 && near(f.path, home));
    // Written over other lines in its new place, it may still be the very same thing.
    return named.length === 1 ? { exact: this.#hash("declarations", named[0]) === gone[0].hash, to: `${named[0].path}#${named[0].name}` } : null;
  }

  testCase(home, gone) {
    const exact = this.#exact("cases", gone);
    if (exact) return { exact: true, to: `${exact.path} › ${exact.name}` };
    const named = gone.literal && gone.name.length > 12 ? (this.#index("cases").byName.get(gone.name) ?? []).filter((f) => near(f.path, home)) : [];
    return named.length === 1 ? { exact: this.#hash("cases", named[0]) === gone.hash, to: `${named[0].path} › ${named[0].name}` } : null;
  }
}

// ── what is new ─────────────────────────────────────────────────────────────────

function newThings(follow, reader, from, to, changes, renamed, findings, add) {
  const casesBy = groupOf(follow.cases, (c) => c.path), hooksBy = groupOf(follow.hooks, (h) => h.path);
  const folders = foldersFollowed(follow, reader, from);
  const arrived = new Set(findings.filter((f) => f.to).map((f) => f.to));
  for (const change of changes) {
    if (change.status === "D" || !isCode(change.path)) continue;
    const home = change.from ?? change.path;
    const view = reader.view(to, change.path);
    if (isGenerated(change.path, view?.text ?? "")) continue;
    if (isTest(change.path)) newCases(change, home, view, reader, from, casesBy, folders, hooksBy, arrived, add);
    else newDeclarations(change, home, view, reader, from, hooksBy, folders, arrived, add);
  }
}

function newCases(change, home, view, reader, from, casesBy, folders, hooksBy, arrived, add) {
  const ours = casesBy.get(home);
  const before = change.status === "A" ? null : reader.view(from, home);
  const old = new Set((before?.cases ?? []).map((c) => c.title));
  const gone = (before?.cases ?? []).filter((c) => !view.titled(c.title).length);
  const known = new Set(gone.map((c) => c.hash));
  for (const c of view.cases) {
    if (old.has(c.title) || known.has(c.hash) || arrived.has(`${change.path} › ${c.title}`)) continue;
    if (!ours) continue;
    const near = nearest(ours, c.title);
    const stand = strongest(near.flatMap((o) => o.stands));
    add({ kind: "case", class: stand === "refused" ? "refused changed" : "new case", path: change.path, name: c.title, rows: near.flatMap((o) => o.rows), stand, isNew: true });
  }
  if (change.status === "A" && !ours) {
    // A test file born beside, or named after, a file that is followed.
    const beside = change.path.replace(/(__tests__\/)?([^/]+)\.(test|spec)\.(\w+)$/, "$2");
    const target = [...hooksBy.keys()].find((p) => p.replace(/\.\w+$/, "") === beside);
    if (target && view.cases.some((c) => !arrived.has(`${change.path} › ${c.title}`))) {
      const hooks = hooksBy.get(target);
      add({ kind: "file", class: strongest(hooks.flatMap((h) => h.stands)) === "refused" ? "refused changed" : "new case", path: change.path, name: `${view.cases.length} cases in a new file`, rows: hooks.flatMap((h) => h.rows), stand: strongest(hooks.flatMap((h) => h.stands)), isNew: true });
    }
  }
}

// A folder is followed when a third of its code is: a new file beside two files out of
// eight hundred says nothing about those two.
function foldersFollowed(follow, reader, from) {
  const all = new Map(), folders = new Map();
  const dirOf = (p) => p.slice(0, p.lastIndexOf("/"));
  for (const p of reader.mirror.tree(from).keys()) if (isCode(p) && !isTest(p)) all.set(dirOf(p), (all.get(dirOf(p)) ?? 0) + 1);
  for (const h of follow.hooks) {
    const dir = dirOf(h.path);
    if (!folders.has(dir)) folders.set(dir, { rows: new Set(), stands: [], files: new Set() });
    const f = folders.get(dir);
    h.rows.forEach((r) => f.rows.add(r));
    f.stands.push(...h.stands); f.files.add(h.path);
  }
  for (const [dir, f] of folders) if (f.files.size * 3 < (all.get(dir) ?? 0)) folders.delete(dir);
  return folders;
}

// The cases whose describe is the closest to a new one's.
function nearest(ours, title) {
  const parts = title.split(" › ");
  let best = 0, list = ours;
  for (const o of ours) {
    const other = o.title.split(" › ");
    let n = 0;
    while (n < parts.length - 1 && n < other.length - 1 && parts[n] === other[n]) n += 1;
    if (n > best) { best = n; list = []; }
    if (n === best && best > 0) list.push(o);
  }
  return list;
}

function newDeclarations(change, home, view, reader, from, hooksBy, folders, arrived, add) {
  const hooks = hooksBy.get(home);
  const isNewer = (d) => d.exported || (d.depth === 2 && isFunction(reader.ts, d)) || (d.kind === "CallExpression" && d.depth <= 2);
  if (hooks && change.status !== "A") {
    const before = reader.view(from, home);
    const old = new Set(before?.declarations.map((d) => d.path) ?? []);
    const gone = (before?.declarations ?? []).filter((d) => d.depth <= 2 && !view.named(d.path).length);
    for (const d of view.declarations) {
      if (!isNewer(d) || d.depth > 2 || old.has(d.path) || gone.some((g) => g.hash === d.hash) || arrived.has(`${change.path}#${d.path}`)) continue;
      add({ kind: "declaration", class: "new near", path: change.path, name: d.path, rows: hooks.flatMap((h) => h.rows), stand: strongest(hooks.flatMap((h) => h.stands)), isNew: true });
    }
    return;
  }
  const folder = folders.get(change.path.slice(0, change.path.lastIndexOf("/")));
  if (change.status === "A" && folder) {
    const exported = view.declarations.filter((d) => d.exported && d.depth === 1 && !arrived.has(`${change.path}#${d.path}`));
    if (exported.length) add({ kind: "file", class: "new near", path: change.path, name: exported.map((d) => d.path).slice(0, 8).join(", "), rows: [], folder: [...folder.rows].sort(), stand: strongest(folder.stands), isNew: true });
  }
}

function unreadable(follow, reader, to, touched, renamed, add) {
  for (const path of new Set([...follow.hooks, ...follow.cases].map((x) => x.path))) {
    if (!touched.has(path)) continue;
    const view = reader.view(to, renamed.get(path) ?? path);
    if (view?.unreadable) add({ kind: "file", class: "cannot be read", path, name: `${view.unreadable} syntax errors for this parser`, rows: [], stand: "taken" });
  }
}

function groupOf(list, key) {
  const map = new Map();
  for (const x of list) { const k = key(x); if (!map.has(k)) map.set(k, []); map.get(k).push(x); }
  return map;
}

// One thing, one finding: a declaration hooked whole and in part, by several rows.
function dedupe(findings) {
  const map = new Map();
  for (const f of findings) {
    const key = `${f.kind} ${f.class} ${f.path} ${f.name}`;
    const known = map.get(key);
    if (known) { known.rows = [...new Set([...known.rows, ...f.rows])].sort(); if (known.via && !f.via) known.via = null; }
    else map.set(key, { ...f });
  }
  return [...map.values()].sort((a, b) => (a.path + a.name < b.path + b.name ? -1 : 1));
}

const isFunction = (ts, d) => ["FunctionDeclaration", "MethodDeclaration", "CallExpression"].includes(d.kind)
  || Boolean(d.node?.initializer && (ts.isArrowFunction(d.node.initializer) || ts.isFunctionExpression(d.node.initializer)));

// What changed beside what is followed: the functions nobody hooked of a file that is,
// and the new files of a folder where a little is. Not findings, and not hidden: a
// behaviour is often finished in the function next to the one that names it.
export function beside(follow, reader, from, to, changes, findings) {
  const hooksBy = groupOf(follow.hooks.filter((h) => strongest(h.stands) !== "refused"), (h) => h.path);
  const dirs = new Set([...hooksBy.keys()].map((p) => p.slice(0, p.lastIndexOf("/"))));
  const found = new Set(findings.map((f) => f.path + "#" + f.name));
  const out = { functions: [], files: [] };
  for (const change of changes) {
    if (change.status === "D" || !isCode(change.path) || isTest(change.path)) continue;
    const home = change.from ?? change.path, hooks = hooksBy.get(home);
    if (change.status === "A") {
      const near = dirs.has(change.path.slice(0, change.path.lastIndexOf("/"))) && !isGenerated(change.path);
      if (near && !findings.some((f) => f.path === change.path || f.to?.startsWith(change.path))) out.files.push(change.path);
      continue;
    }
    if (!hooks) continue;
    const a = reader.view(from, home), b = reader.view(to, change.path);
    if (!a || !b) continue;
    const hooked = new Set(hooks.filter((h) => !h.parts).map((h) => h.decl));
    const names = [];
    for (const d of b.declarations) {
      if (d.depth > 2 || !isFunction(reader.ts, d) || hooked.has(d.path) || found.has(`${change.path}#${d.path}`)) continue;
      if (d.depth === 1 && b.declarations.some((x) => x.depth === 2 && x.path.startsWith(`${d.path}.`) && isFunction(reader.ts, x))) continue;
      const old = a.named(d.path);
      if (old.length && !old.some((o) => o.hash === d.hash)) names.push(d.path);
    }
    if (names.length) out.functions.push({ path: home, names, rows: [...new Set(hooks.flatMap((h) => h.rows))].sort() });
  }
  return out;
}

// The test files whose cases we took and whose helpers changed: a case can change its
// meaning there and keep its own text. Told apart, because most of it is plumbing.
export function setupChanged(follow, reader, from, to, changes) {
  const taken = new Set(follow.cases.filter((c) => strongest(c.stands) === "taken").map((c) => c.path));
  const out = [];
  for (const change of changes) {
    const home = change.from ?? change.path;
    if (change.status === "D" || !taken.has(home)) continue;
    const a = reader.view(from, home), b = reader.view(to, change.path);
    if (a && b && a.setup !== b.setup) out.push({ path: home, rows: [...new Set(follow.cases.filter((c) => c.path === home).flatMap((c) => c.rows))].sort() });
  }
  return out;
}
