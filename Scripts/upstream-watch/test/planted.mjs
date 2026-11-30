// A small project of somebody else's, made on the spot, with a history of two commits:
// what LampBoard took, and one change planted on purpose.
import { execFileSync } from "node:child_process";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { loadParser } from "../lib/parser.mjs";
import { Mirror } from "../lib/mirror.mjs";
import { Reader } from "../lib/snapshot.mjs";
import { beside, compare, followed, setupChanged } from "../lib/compare.mjs";
import { hookFor } from "../lib/verify.mjs";

export const ts = loadParser();

export const BASE = {
  "src/throttle.ts": `// The throttle.
import { a, b } from "./other";
const BASE_MS = 1000;
const helper = (n: number) => n * 2;
export const LIMIT = 3;
export function wait(streak: number): number {
  const power = Math.pow(2, streak);
  if (streak < 1) return 0;
  return helper(Math.min(BASE_MS * power, 60000));
}
export class Gate {
  open = true;
  check(x: number) { return this.open && x > 1; }
}
export interface Shape { name: string; count?: number }
export default function (x: number) { return x + 1; }
`,
  "src/service.ts": `export function makeService(db: any) {
  const list = async (id: string) => db.all(id);
  return {
    list,
    async update(id: string, patch: any) {
      const row = await db.get(id);
      if (!row) throw new Error("not found");
      if (row.closed) throw new Error("closed");
      await db.set(id, { ...row, ...patch });
      logger.info("updated");
      return row;
    },
    remove: async (id: string) => db.del(id),
  };
}
`,
  "src/routes.ts": `export function routes(router: any, svc: any) {
  router.get("/things/:id", async (req: any, res: any) => { res.json(await svc.list(req.params.id)); });
  router.post("/things", async (req: any, res: any) => { res.json(await svc.update("a", req.body)); });
}
`,
  "src/twice.ts": `export function one(flag: boolean) {
  if (flag) { const value = () => 1; return value(); }
  const value = () => 2;
  return value();
}
`,
  "src/Card.tsx": `export function Card({ title }: { title: string }) {
  return <div className="a b" style={{ top: 1 }}><h1 id="x">{title}</h1><p>Waiting</p></div>;
}
`,
  "src/pack.ts": `export function pack(ms: number) {
  const unit = "ms";
  return { ms, unit };
}
`,
  "src/throttle.test.ts": `import { describe, expect, it } from "vitest";
import { wait } from "./throttle";
const CASES = [[1, 2000], [2, 4000]] as const;
const expectWait = (s: number, ms: number) => expect(wait(s)).toBe(ms);
describe("wait", () => {
  it("is zero with no streak", () => { expect(wait(0)).toBe(0); });
  it.each(CASES)("doubles for %i", (s, ms) => { expectWait(s, ms); });
  it("has an inline table", () => { expect(wait(3)).toBe(8000); });
  for (const s of [4, 5]) {
    it(\`stays under the cap at \${s}\`, () => { expect(wait(s)).toBeLessThan(120001); });
  }
});
`,
  "src/table.test.ts": `import { describe, expect, it } from "vitest";
import { pack } from "./pack";
const ROWS = [{ name: "one second", ms: 1000 }, { name: "two", ms: 2000 }];
describe("pack", () => {
  it("is staged", async () => { const db = await Promise.resolve({ id: "a" }); expect(pack(1).unit).toBe("ms"); void db; });
  for (const row of ROWS) {
    it(\`packs: \${row.name}\`, () => { expect(pack(row.ms).ms).toBe(row.ms); });
  }
  it.each([{ name: "a", ms: 1 }, { name: "b", ms: 2 }])("by name $name", ({ ms }) => { expect(pack(ms).ms).toBe(ms); });
  describe("again", () => {
    const ROWS = [{ name: "its own", ms: 5 }];
    for (const row of ROWS) it(\`inside \${row.name}\`, () => { expect(pack(row.ms).ms).toBe(5); });
  });
  it.each([["x", 1], ["y", 2]])("by place %s", (_n, ms) => { expect(pack(ms as number).ms).toBe(ms); });
});
`,
  "src/refused.test.ts": `import { it, expect } from "vitest";
it("talks to several people", () => { expect(1).toBe(1); });
`,
  "docs/manual.md": `# Manual

## Asking

Ask once, with a key.

## Waiting

Say what you wait for.
`,
  "src/refused.ts": `export function multiTenant(a: string) { return a + "-tenant"; }
`,
  "src/later.ts": `export function notYet(a: number) { return a - 1; }
`,
};

function write(root, files) {
  for (const [path, text] of Object.entries(files)) {
    if (text === null) { rmSync(join(root, path)); continue; }
    mkdirSync(dirname(join(root, path)), { recursive: true });
    writeFileSync(join(root, path), text);
  }
}

const git = (root, ...args) => execFileSync("git", ["-C", root, "-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false", ...args], { stdio: ["ignore", "pipe", "pipe"] }).toString().trim();

// The register of the planted project: what was taken, refused and left for later.
export function registerFor(reader, commit) {
  const hook = (spec) => hookFor(reader, commit, spec);
  const cases = (file, became) => ({ file, of: reader.view(commit, file).cases.map((c) => ({ title: c.title, hash: c.hash, class: "P", became })) });
  const line = (id, how, state, theirs, list, extra = {}) => ({ id, words: id, how, state, theirs, cases: list, ours: [], baseline: commit, lastLooked: commit, ...extra });
  return {
    head: { baseline: commit, rows: 8 },
    lines: [
      line("T-A1", "ported", "delivered", [hook("src/throttle.ts#wait"), hook("src/throttle.ts#LIMIT"), hook("src/throttle.ts#Gate.check"), hook("src/throttle.ts#default"), hook("src/throttle.ts#Shape")], [cases("src/throttle.test.ts", "same")]),
      line("T-A2", "adapted", "delivered", [hook("src/service.ts#makeService.update")], []),
      line("T-A3", "adapted", "delivered", [hook("src/routes.ts#routes.POST /things")], []),
      line("T-A4", "ported", "delivered", [hook("src/twice.ts#one.value"), hook("src/pack.ts#pack"), hook("src/Card.tsx#Card")], [cases("src/table.test.ts", "same")]),
      line("T-A5", "ported", "delivered", [hook("docs/manual.md#Asking")], []),
      line("T-R1", "not-taken", "refused", [hook("src/refused.ts#multiTenant")], [cases("src/refused.test.ts", "not-ported")]),
      line("T-L1", "later", "to do", [{ ...hook("src/later.ts#notYet"), decl: "•••Yet" }], []),
      line("T-P1", "ported", "delivered", [hook("src/service.ts#makeService.update:7-8")], []),
    ],
  };
}

export function planted(change, { base = {}, use = null } = {}) {
  const root = mkdtempSync(join(tmpdir(), "upstream-watch-test-"));
  try {
    git(root, "init", "-q", "-b", "master");
    write(root, { ...BASE, ...base });
    git(root, "add", "-A"); git(root, "commit", "-q", "-m", "base");
    const from = git(root, "rev-parse", "HEAD");
    write(root, change);
    git(root, "add", "-A"); git(root, "commit", "-q", "--allow-empty", "-m", "change");
    const to = git(root, "rev-parse", "HEAD");
    const reader = new Reader(ts, new Mirror(root));
    const register = registerFor(reader, from);
    const changes = reader.mirror.changes(from, to);
    const follow = followed(register, reader, from);
    const findings = compare(register, reader, from, to, { changes, followed: follow });
    const run = { findings, setup: setupChanged(follow, reader, from, to, changes), beside: beside(follow, reader, from, to, changes, findings), register, reader, from, to };
    if (use) run.used = use(run);
    return run;
  } finally { rmSync(root, { recursive: true, force: true }); }
}

// «class path#name» of each finding: what a test compares.
export const said = (findings) => findings.map((f) => `${f.class}: ${f.path}${f.kind === "case" ? " › " : "#"}${f.name}`).sort();
export const edit = (path, from, to) => {
  const text = BASE[path];
  if (!text.includes(from)) throw new Error(`${path} has no «${from}»`);
  return { [path]: text.replace(from, to) };
};
