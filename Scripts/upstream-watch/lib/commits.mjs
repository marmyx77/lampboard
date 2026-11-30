// Which commits did it: the history between two points, one commit at a time.
import { compare, followed } from "./compare.mjs";

export function commitsBetween(mirror, from, to) {
  const raw = mirror.git("log", "--first-parent", "--reverse", "--format=%H%x09%P%x09%cI%x09%s", `${from}..${to}`);
  return raw.split("\n").filter(Boolean).map((l) => {
    const [hash, parents, at, ...subject] = l.split("\t");
    return { hash, parent: parents.split(" ")[0], at, subject: subject.join("\t") };
  });
}

// Each commit against its parent. Only what it touches of what is followed is read.
export function perCommit(register, reader, from, to, each = () => {}, given = null) {
  const out = [];
  let follow = given;
  for (const c of commitsBetween(reader.mirror, from, to)) {
    const changes = reader.mirror.changes(c.parent, c.hash);
    follow ??= followed(register, reader, c.parent);
    const paths = new Set([...follow.hooks, ...follow.cases].map((x) => x.path));
    const folders = new Set([...paths].map((p) => p.slice(0, p.lastIndexOf("/"))));
    const near = changes.some((x) => paths.has(x.path) || paths.has(x.from) || folders.has(x.path.slice(0, x.path.lastIndexOf("/"))));
    const findings = near ? compare(register, reader, c.parent, c.hash, { changes, followed: follow }) : [];
    // A path that moved is followed at its new place from here on.
    if (changes.some((x) => x.status === "R" && paths.has(x.from)) || findings.some((f) => f.to)) relocate(follow, changes, findings);
    out.push({ ...c, touches: near, findings });
    each(out.at(-1), out.length);
  }
  return out;
}

function relocate(follow, changes, findings) {
  const renamed = new Map(changes.filter((c) => c.status === "R").map((c) => [c.from, c.path]));
  for (const x of [...follow.hooks, ...follow.cases]) if (renamed.has(x.path)) x.path = renamed.get(x.path);
  for (const f of findings) {
    if (!f.to) continue;
    if (f.kind === "declaration" && f.to.includes("#")) {
      const [path, decl] = f.to.split("#");
      for (const h of follow.hooks) if (h.path === f.path && h.decl === f.name) Object.assign(h, { path, decl });
    } else if (f.kind === "case" && f.to.includes(" › ")) {
      const [path, ...title] = f.to.split(" › ");
      for (const c of follow.cases) if (c.path === f.path && c.title === f.name) Object.assign(c, { path, title: title.join(" › ") });
    }
  }
}
