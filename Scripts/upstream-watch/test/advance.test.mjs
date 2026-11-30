// The register goes on only when nothing is open, and says the truth at the new commit.
import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { advance, disposition } from "../lib/advance.mjs";
import { verify } from "../lib/verify.mjs";
import { unmask } from "../lib/register.mjs";
import { reportText } from "../lib/report.mjs";
import { BASE, edit, planted } from "./planted.mjs";

function advanced(change, dispositions, use = null) {
  const dir = mkdtempSync(join(tmpdir(), "upstream-advance-"));
  try {
    const run = planted(change, { use: (r) => {
      const at = (commit, path) => r.reader.view(commit, path);
      at(r.from, "src/throttle.ts"); at(r.to, "src/throttle.ts");
      const result = { from: r.from, to: r.to, findings: r.findings };
      const before = JSON.parse(JSON.stringify(r.register));
      const done = advance({ mirror: r.reader.mirror, register: r.register, reader: r.reader }, result, join(dir, "changes.jsonl"), join(dir, "register.jsonl"), dispositions);
      const kept = done.open.length ? null : readFileSync(join(dir, "register.jsonl"), "utf8").split("\n").filter(Boolean).map((l) => JSON.parse(l));
      return { done, kept, before, extra: use?.({ ...r, before, kept }) };
    } });
    return { ...run.used, run };
  } finally { rmSync(dir, { recursive: true, force: true }); }
}

test("one finding without a disposition holds everything", () => {
  const change = { ...edit("src/throttle.ts", "streak < 1", "streak < 2"), ...edit("src/later.ts", "a - 1", "a - 2") };
  const { done } = advanced(change, [{ path: "src/throttle.ts", disposition: "take", why: "a fix" }]);
  assert.deepEqual(done.open, ["later changed: src/later.ts#notYet"]);
});

test("a disposition with no reason, or of no known kind, is none", () => {
  const f = { class: "code changed", path: "a.ts", name: "x" };
  assert.equal(disposition([{ path: "a.ts", disposition: "take", why: " " }], f), null);
  assert.equal(disposition([{ path: "a.ts", disposition: "skip", why: "because" }], f), null);
  assert.equal(disposition([{ path: "a.ts", name: "y", disposition: "take", why: "because" }], f), null);
  assert.equal(disposition([{ path: "a.ts", disposition: "later", why: "all" }, { path: "a.ts", name: "x", disposition: "take", why: "this" }], f).disposition, "take");
});

test("gone on, the hashes are the new commit's, and what is taken stays open on its line", () => {
  const { done, kept, run } = advanced(edit("src/throttle.ts", "streak < 1", "streak < 2"), [{ path: "src/throttle.ts", disposition: "take", why: "a fix" }]);
  assert.deepEqual(done.open, []);
  const line = kept.find((l) => l.id === "T-A1");
  assert.deepEqual(line.open, ["code changed: src/throttle.ts#wait"]);
  assert.equal(line.lastLooked, run.to.slice(0, 8));
  assert.notEqual(line.theirs[0].hash, run.reader.view(run.from, "src/throttle.ts").named("wait")[0].hash);
  assert.equal(line.theirs[0].hash, run.reader.view(run.to, "src/throttle.ts").named("wait")[0].hash);
  assert.equal(kept.find((l) => l.id === "T-A2").open, undefined);
});

test("a new case enters the line of the cases beside it, with what was decided", () => {
  const T = "src/throttle.test.ts";
  const { kept } = advanced(edit(T, "  it(\"has an inline", "  it(\"is new\", () => { expect(wait(9)).toBe(60000); });\n  it(\"has an inline"), [{ path: T, disposition: "not-for-us", why: "their screen" }]);
  const c = kept.find((l) => l.id === "T-A1").cases[0].of.find((x) => x.title === "wait › is new");
  assert.equal(c.became, "not-ported");
  assert.equal(c.why, "their screen");
});

test("what moved is followed at its new place, what is gone is marked", () => {
  const moved = BASE["src/throttle.ts"];
  const renamed = advanced({ "src/throttle.ts": null, "src/brake.ts": moved }, []);
  assert.ok(renamed.kept.find((l) => l.id === "T-A1").theirs.every((h) => h.path === "src/brake.ts"));
  const gone = advanced({ "src/later.ts": null }, [{ path: "src/later.ts", disposition: "not-for-us", why: "they dropped it" }]);
  assert.ok(gone.kept.find((l) => l.id === "T-L1").theirs[0].gone);
});

test("verify says which hash does not match, and which thing is not there; after going on it matches again", () => {
  const { extra } = advanced(edit("src/throttle.ts", "streak < 1", "streak < 2"), [{ path: "src/throttle.ts", disposition: "take", why: "a fix" }], ({ reader, before, kept }) => {
    const good = verify(before, reader).out.length;
    const after = verify({ head: kept[0], lines: kept.slice(1) }, reader).out.length;
    before.lines[0].theirs[0].hash = "000000000000";
    before.lines[1].theirs[0].decl = "makeService.gone";
    before.lines[0].cases[0].of[0].hash = "000000000000";
    return { good, after, said: verify(before, reader).out };
  });
  assert.equal(extra.good, 0);
  assert.equal(extra.after, 0);
  assert.ok(extra.said.some((s) => s.includes("src/throttle.ts#wait does not match")));
  assert.ok(extra.said.some((s) => s.includes("makeService.gone is not there")));
  assert.ok(extra.said.some((s) => s.includes("is zero with no streak does not match")));
});

test("three dots stand for one name only, or for none", () => {
  assert.equal(unmask("a/•••/b.ts", ["a/secret/b.ts", "a/b.ts"]), "a/secret/b.ts");
  assert.equal(unmask("a/•••/b.ts", ["a/one/b.ts", "a/two/b.ts"]), null);
  assert.equal(unmask("plain.ts", []), "plain.ts");
});

test("the report says what is open and what is not seen", () => {
  const { run } = advanced(edit("src/throttle.ts", "streak < 1", "streak < 2"), []);
  const result = { from: run.from, to: run.to, at: "2026-01-01", commits: 1, followed: { hooks: 1, cases: 1 }, findings: run.findings, setup: [], notes: [], blind: { casesWithATitleMadeAtRunTime: 1, casesInALoop: 1, notAtThisCommit: 0 } };
  assert.match(reportText(result, run.register), /Open: 1\./);
  assert.match(reportText(result, run.register, [{ path: "src/throttle.ts", disposition: "take", why: "a fix" }]), /Open: 0\.[\s\S]*\*\*take\*\*: a fix/);
  assert.match(reportText(result, run.register), /## Not seen/);
});


test("a name the register may not hold is followed, and stays three dots after going on", () => {
  const { kept, run } = advanced(edit("src/later.ts", "a - 1", "a - 2"), [{ path: "src/later.ts", disposition: "later", why: "not built" }]);
  const hook = kept.find((l) => l.id === "T-L1").theirs[0];
  assert.equal(hook.decl, "•••Yet");
  assert.equal(hook.gone, undefined);
  assert.equal(hook.hash, run.reader.view(run.to, "src/later.ts").named("notYet")[0].hash);
});
