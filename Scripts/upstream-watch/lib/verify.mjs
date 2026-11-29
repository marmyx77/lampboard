// Do the hashes of the register match the commit each line was last looked at?
import { unmask } from "./register.mjs";
import { isCode } from "./snapshot.mjs";
import { piecesAt, pieceHash, paragraphs, textHash } from "./parts.mjs";

export function verify(register, reader) {
  const out = [];
  let looked = 0;
  for (const line of register.lines) {
    const commit = reader.mirror.resolve(line.lastLooked);
    const tree = [...reader.mirror.tree(commit).keys()];
    for (const hook of line.theirs) {
      if (hook.gone) continue;
      looked += 1;
      const path = unmask(hook.path, tree);
      const view = path ? reader.view(commit, path) : null;
      if (!view) { out.push(`${line.id}: ${hook.path} is not at ${line.lastLooked}`); continue; }
      if (hook.decl === "*") {
        const fits = hook.parts ? hook.parts.every((p) => view.pieces.has(p)) : view.whole === hook.hash;
        if (!fits) out.push(`${line.id}: ${hook.path} does not match`);
        continue;
      }
      const decl = unmask(hook.decl, view.declarations.map((d) => d.path));
      const found = decl ? view.named(decl) : [];
      if (!found.length) out.push(`${line.id}: ${hook.path}#${hook.decl} is not there`);
      else if (hook.parts ? !hook.parts.every((p) => found.some((d) => view.partsOf(d).has(p))) : !found.some((d) => d.hash === hook.hash)) {
        out.push(`${line.id}: ${hook.path}#${hook.decl} does not match`);
      }
    }
    for (const group of line.cases) {
      const path = unmask(group.file, tree);
      const view = path ? reader.view(commit, path) : null;
      for (const c of group.of) {
        if (c.gone) continue;
        looked += 1;
        if (!view) { out.push(`${line.id}: ${group.file} is not at ${line.lastLooked}`); break; }
        const title = unmask(c.title, view.cases.map((x) => x.title));
        const found = title ? view.titled(title) : [];
        if (!found.length) out.push(`${line.id}: ${group.file} › ${c.title} is not there`);
        else if (!found.some((x) => x.hash === c.hash)) out.push(`${line.id}: ${group.file} › ${c.title} does not match`);
      }
    }
  }
  return { out, looked };
}

// A hook for the register: path#declaration, path#* or path#declaration:from-to.
export function hookFor(reader, commit, spec) {
  const m = spec.match(/^([^#]+)#(.+?)(?::(\d+)(?:-(\d+))?)?$/);
  if (!m) throw new Error(`«${spec}»: path#declaration, path#* or path#declaration:from-to`);
  const [, path, decl, from, to] = m;
  const view = reader.view(commit, path);
  if (!view) throw new Error(`${path} is not at ${commit.slice(0, 8)}`);
  const lines = from ? `${from}${to ? `-${to}` : ""}` : null;
  if (decl === "*") {
    if (!lines) return { path, decl, hash: textHash(view.text) };
    const parts = paragraphs(view.text).filter((p) => p.end >= +from && p.start <= +(to ?? from)).map((p) => p.hash);
    if (!parts.length) throw new Error(`${path}: no paragraph at ${lines}`);
    return { path, decl, lines, parts };
  }
  const found = view.named(decl);
  if (!found.length) {
    const near = view.declarations.filter((d) => d.path.endsWith(decl.split(".").pop())).map((d) => d.path).slice(0, 5);
    throw new Error(`${path}#${decl} is not there${near.length ? `; near: ${near.join(", ")}` : ""}`);
  }
  if (!lines) return { path, decl, hash: found[0].hash };
  if (!isCode(path)) throw new Error("a part of a section: use path#*:from-to");
  const parts = found.flatMap((d) => piecesAt(reader.ts, view.source, d.node, +from, +(to ?? from))).map((n) => pieceHash(reader.ts, n));
  if (!parts.length) throw new Error(`${path}#${decl}: no statement at ${lines}`);
  return { path, decl, lines, parts };
}
