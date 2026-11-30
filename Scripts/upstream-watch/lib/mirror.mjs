// Reading a Git mirror without writing to it: no checkout, no fetch, no index.
import { spawnSync } from "node:child_process";
import { existsSync } from "node:fs";

export class Mirror {
  #blobs = new Map();
  #trees = new Map();
  #bytes = 0;

  constructor(path) {
    this.path = path;
    if (!existsSync(path)) throw new Error(`no mirror at ${path}`);
  }

  git(...args) {
    const r = spawnSync("git", ["-C", this.path, ...args], { maxBuffer: 1 << 30, encoding: "utf8", env: { ...process.env, GIT_OPTIONAL_LOCKS: "0" } });
    if (r.status !== 0) throw new Error(`git ${args[0]}: ${(r.stderr || "").trim().split("\n")[0]}`);
    return r.stdout;
  }

  resolve(ref) { return this.git("rev-parse", "--verify", `${ref}^{commit}`).trim(); }
  has(ref) { try { this.resolve(ref); return true; } catch { return false; } }

  // path -> blob, for the whole tree of a commit.
  tree(commit) {
    if (!this.#trees.has(commit)) {
      const map = new Map();
      for (const row of this.git("ls-tree", "-r", "-z", commit).split("\0")) {
        if (!row) continue;
        const [meta, path] = row.split("\t");
        map.set(path, meta.split(" ")[2]);
      }
      this.#trees.set(commit, map);
      if (this.#trees.size > 6) this.#trees.delete(this.#trees.keys().next().value);
    }
    return this.#trees.get(commit);
  }

  // Loads many blobs in one go; text() then costs nothing.
  load(commit, paths) {
    const tree = this.tree(commit);
    const want = [...new Set(paths.map((p) => tree.get(p)).filter((b) => b && !this.#blobs.has(b)))];
    if (!want.length) return;
    const r = spawnSync("git", ["-C", this.path, "cat-file", "--batch"], { input: want.join("\n") + "\n", maxBuffer: 1 << 30 });
    if (r.status !== 0) throw new Error("git cat-file failed");
    let at = 0;
    for (const blob of want) {
      const end = r.stdout.indexOf(10, at);
      const [, type, size] = r.stdout.subarray(at, end).toString().split(" ");
      if (type !== "blob") throw new Error(`${blob}: ${type}`);
      this.#keep(blob, r.stdout.subarray(end + 1, end + 1 + Number(size)).toString("utf8"));
      at = end + 1 + Number(size) + 1;
    }
  }

  // The oldest go when there are too many: a file is read again at little cost.
  #keep(blob, text) {
    this.#blobs.set(blob, text);
    this.#bytes += text.length;
    for (const [old, t] of this.#blobs) {
      if (this.#bytes < 400e6 || old === blob) break;
      this.#blobs.delete(old);
      this.#bytes -= t.length;
    }
  }

  text(commit, path) {
    const blob = this.tree(commit).get(path);
    if (!blob) return null;
    this.load(commit, [path]);
    return this.#blobs.get(blob);
  }

  blob(commit, path) { return this.tree(commit).get(path) ?? null; }

  // path -> the commits that touched it, newest first, in one reading of the history.
  touching(a, b) {
    const map = new Map();
    let commit = null;
    for (const row of this.git("log", "--no-merges", "--format=%x00%h %cs %s", "--name-only", `${a}..${b}`).split("\n")) {
      if (row.startsWith("\0")) commit = row.slice(1);
      else if (row) { if (!map.has(row)) map.set(row, []); map.get(row).push(commit); }
    }
    return map;
  }

  // What happened to files between two commits, renames followed.
  changes(a, b) {
    const rows = [];
    const raw = this.git("diff", "--name-status", "-z", "-M40%", "-l30000", a, b).split("\0").filter(Boolean);
    for (let i = 0; i < raw.length;) {
      const status = raw[i][0];
      if (status === "R" || status === "C") { rows.push({ status, from: raw[i + 1], path: raw[i + 2] }); i += 3; }
      else { rows.push({ status, path: raw[i + 1] }); i += 2; }
    }
    return rows;
  }
}
