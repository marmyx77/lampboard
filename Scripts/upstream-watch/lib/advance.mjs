// Going on to a later commit: only when every finding has a disposition. What was
// decided is kept (Ported/paperclip/changes.jsonl), the lines' hashes are made again at
// the new commit, and what was found and is to be taken stays open on its line.
import { appendFileSync, existsSync, readFileSync, writeFileSync } from "node:fs";
import { hookFor } from "./verify.mjs";
import { QUIET } from "./compare.mjs";
import { unmask } from "./register.mjs";

export const DISPOSITIONS = new Set(["take", "later", "not-for-us", "no-effect"]);

// A disposition names a class and a path, and a name when it is for one finding only.
export function disposition(list, f) {
  const fits = (d) => d.path === f.path && (!d.class || d.class === f.class) && (!d.name || d.name === f.name);
  const said = list.filter(fits).sort((a, b) => Number(Boolean(b.name)) - Number(Boolean(a.name)) || Number(Boolean(b.class)) - Number(Boolean(a.class)))[0];
  return said && DISPOSITIONS.has(said.disposition) && said.why?.trim() ? said : null;
}

export function readDispositions(path) {
  return path && existsSync(path) ? readFileSync(path, "utf8").split("\n").filter(Boolean).map((l) => JSON.parse(l)) : [];
}

export function openFindings(result, list) {
  return result.findings.filter((f) => !QUIET.has(f.class) && !disposition(list, f));
}

export function advance({ mirror, register, reader }, result, changesPath, registerPath, dispositions) {
  const open = openFindings(result, dispositions);
  if (open.length) return { open: open.map((f) => `${f.class}: ${f.path}${f.kind === "case" ? " › " : "#"}${f.name}`), written: 0 };
  const to = mirror.resolve(result.to), short = to.slice(0, 8);
  const byThing = new Map(result.findings.map((f) => [`${f.kind} ${f.path} ${f.name}`, f]));
  const tree = [...mirror.tree(to).keys()];
  for (const line of register.lines) {
    line.theirs = line.theirs.map((hook) => (hook.gone ? hook : hookAt(reader, result, tree, hook, byThing, short)));
    for (const group of line.cases) group.of = group.of.map((c) => (c.gone ? c : caseAt(reader, result, tree, group, c, byThing, short)));
    line.cases = regroup(line.cases);
    addNew(line, result, dispositions, reader, to, short);
    const taken = result.findings.filter((f) => f.rows.includes(line.id) && disposition(dispositions, f)?.disposition === "take").map((f) => `${f.class}: ${f.path}${f.kind === "case" ? " › " : "#"}${f.name}`);
    if (taken.length) line.open = [...new Set([...(line.open ?? []), ...taken])];
    line.lastLooked = short;
  }
  writeFileSync(registerPath, [register.head, ...register.lines].map((l) => JSON.stringify(l)).join("\n") + "\n");
  const kept = result.findings.filter((f) => !QUIET.has(f.class)).map((f) => {
    const d = disposition(dispositions, f);
    return JSON.stringify({ from: result.from.slice(0, 8), to: short, class: f.class, path: f.path, name: f.name, rows: f.rows, disposition: d.disposition, why: d.why, by: d.by ?? "an agent" });
  });
  if (kept.length) appendFileSync(changesPath, kept.join("\n") + "\n");
  return { open: [], written: kept.length };
}

function hookAt(reader, result, tree, hook, byThing, short) {
  const f = byThing.get(`declaration ${unmask(hook.path, tree) ?? hook.path} ${hook.decl}`);
  if (f?.class === "gone") return { ...hook, gone: short };
  const [path, decl] = f?.to?.includes("#") ? f.to.split("#") : [f?.to ?? hook.path, hook.decl];
  const real = unmask(path, tree);
  if (hook.parts) return partAt(reader, result, { ...hook, path }, real, decl, short);
  try { return { ...hook, path, decl, hash: hookFor(reader, result.to, `${real}#${decl}`).hash }; } catch { return { ...hook, gone: short }; }
}

// A part that changed is read again where its lines were, moved by what came before it:
// the pieces still there are kept, and the others are dropped with the change.
function partAt(reader, result, hook, path, decl, short) {
  const view = path ? reader.view(result.to, path) : null;
  if (!view) return { ...hook, gone: short };
  const there = decl === "*" ? view.pieces : new Set(view.named(decl).flatMap((d) => [...view.partsOf(d)]));
  const parts = hook.parts.filter((p) => there.has(p));
  if (parts.length) return { ...hook, decl, parts };
  const whole = decl === "*" ? null : view.named(decl)[0];
  return whole ? { path: hook.path, decl, hash: whole.hash } : { ...hook, gone: short };
}

function caseAt(reader, result, tree, group, c, byThing, short) {
  const f = byThing.get(`case ${unmask(group.file, tree) ?? group.file} ${c.title}`);
  if (f?.class === "gone") return { ...c, gone: short };
  const [file, ...title] = f?.to?.includes(" › ") ? f.to.split(" › ") : [f?.to ?? group.file, c.title];
  const view = reader.view(result.to, unmask(file, tree) ?? file);
  const name = view ? unmask(title.join(" › "), view.cases.map((x) => x.title)) : null;
  const list = name ? view.titled(name) : [];
  const found = list.find((x) => x.hash === c.hash) ?? list[0];
  if (!found) return { ...c, gone: short };
  return { ...c, title: title.join(" › "), hash: found.hash, ...(file !== group.file ? { file } : {}) };
}

function regroup(groups) {
  const map = new Map();
  for (const g of groups) for (const { file, ...c } of g.of) {
    const path = file ?? g.file;
    if (!map.has(path)) map.set(path, []);
    map.get(path).push(c);
  }
  return [...map].map(([file, of]) => ({ file, of }));
}

function addNew(line, result, dispositions, reader, to, short) {
  for (const f of result.findings) {
    if (!f.isNew || f.kind !== "case" || !f.rows.includes(line.id)) continue;
    const d = disposition(dispositions, f);
    const found = reader.view(to, f.path)?.titled(f.name)[0];
    if (!found || line.cases.some((g) => g.file === f.path && g.of.some((c) => c.title === f.name))) continue;
    const c = { title: f.name, hash: found.hash, class: "A", became: d.disposition === "not-for-us" || d.disposition === "no-effect" ? "not-ported" : "later", why: d.why, since: short };
    const group = line.cases.find((g) => g.file === f.path);
    if (group) group.of.push(c); else line.cases.push({ file: f.path, of: [c] });
  }
}
