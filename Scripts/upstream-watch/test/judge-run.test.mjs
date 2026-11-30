// What the runs say: their answer beside ours, by case and by function.
import { test } from "node:test";
import assert from "node:assert/strict";
import { existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { spawnSync } from "node:child_process";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { compare, knownKey } from "../judge/compare.mjs";
import { caseFacts, fits, functionFacts, oldFacts } from "../judge/facts.mjs";

const judge = join(dirname(fileURLToPath(import.meta.url)), "..", "judge");
const call = (o) => ({ fn: "s/t.ts#computeIssueRewakeCooldownMs", file: "s/t.test.ts", test: "wait > doubles for 3", args: [3], out: 8, ...o });
const said = (c, a, known) => compare([c], new Map(a === undefined ? [] : [[0, { i: 0, ...a }]]), known)[0].says;

test("the same, otherwise, not ours, nobody's", () => {
  assert.equal(said(call(), { out: 8 }), "same");
  assert.equal(said(call(), { out: 9 }), "differs");
  assert.equal(said(call(), { skip: "no" }), "not ours to answer");
  assert.equal(said(call(), undefined), "no adapter");
  assert.equal(said(call({ fn: "x.ts#nobody" }), { out: 8 }), "no adapter");
});
test("a throw is an answer only where the projection knows one", () => {
  assert.equal(said(call({ out: undefined, threw: { __error: "x" } }), { out: 8 }), "not ours to answer");
  assert.equal(said(call({ fn: "a.ts#assertHarnessTestPassed", out: undefined, threw: { code: "c" } }), { out: "c" }), "same");
});
test("the order of keys is no difference, the order of a list is", () => {
  const m = (args) => call({ fn: "m.ts#parseClaudeModelId", out: args });
  assert.equal(said(m({ a: 1, b: 2 }), { out: { b: 2, a: 1 } }), "same");
  assert.equal(said(m([1, 2]), { out: [2, 1] }), "differs");
});
test("what differed when we took it is not «we now differ»; another answer is", () => {
  const known = { [knownKey({ ...call(), theirs: 8 })]: "decided" };
  assert.equal(said(call(), { out: 9 }, known), "differed already");
  assert.equal(said(call({ out: 7 }), { out: 9 }, known), "differs");
});

const judged = (o) => [{ can: "by hand", path: "s/t.test.ts", title: "wait › doubles for %i", calls: ["s/t.ts#computeIssueRewakeCooldownMs", "s/t.ts#THRESHOLD"], ...o }];
const answer = (o) => ({ ...call(), says: "same", ...o });
test("a case is the same only when all it calls was answered, and alike", () => {
  const key = "s/t.test.ts › wait › doubles for %i";
  assert.equal(caseFacts(judged(), [answer()])[key].says, "same");
  assert.equal(caseFacts(judged(), [answer(), answer({ says: "differs", ours: 1, theirs: 2 })])[key].says, "differs");
  assert.equal(caseFacts(judged(), [answer(), answer({ says: "not ours to answer" })])[key], undefined);
  assert.equal(caseFacts(judged({ calls: ["s/t.ts#computeIssueRewakeCooldownMs", "s/t.ts#other"] }), [answer()])[key], undefined);
  assert.equal(caseFacts(judged(), [answer({ test: "wait > something else" })])[key], undefined);
  assert.equal(caseFacts(judged({ can: "no" }), [answer()])[key], undefined);
  assert.equal(caseFacts(judged(), [answer({ says: "differed already" })])[key], undefined);
  assert.equal(caseFacts(judged(), [answer(), answer({ says: "differed already" })])[key], undefined);
});
test("a title made at run time fits what it makes", () => {
  assert.ok(fits("a %s (b)")("a x (b)"));
  assert.ok(!fits("a %s (b)")("z x (b)"));
  assert.ok(!fits("a (b)")("a (c)"));
});
test("a function: distinct inputs are counted, the same one twice is one", () => {
  const of = functionFacts([answer(), answer(), answer({ args: [4] }), answer({ args: [5], says: "no adapter" })]);
  assert.deepEqual(of["s/t.ts#computeIssueRewakeCooldownMs"], { says: "same", inputs: 2, differ: 0 });
  assert.equal(functionFacts([answer(), answer({ args: [9], says: "differed already" })])["s/t.ts#computeIssueRewakeCooldownMs"].says, "differed already");
  assert.equal(functionFacts([answer(), answer({ args: [9], says: "differs" })])["s/t.ts#computeIssueRewakeCooldownMs"].says, "differs");
});
test("a case that passes on their old code is no news; one that failed, or did not run, says nothing", () => {
  const dir = mkdtempSync(join(tmpdir(), "upstream-old-"));
  try {
    writeFileSync(join(dir, "files.txt"), "a.test.ts\nb.test.ts\n");
    writeFileSync(join(dir, "r1.json"), JSON.stringify({ testResults: [{ assertionResults: [{ ancestorTitles: ["g"], title: "one", status: "passed" }, { ancestorTitles: ["g"], title: "two", status: "failed" }, { ancestorTitles: ["g"], title: "three", status: "pending" }] }] }));
    const f = (path, name) => ({ kind: "case", class: "new case", path, name });
    assert.deepEqual(oldFacts(dir, [f("a.test.ts", "g › one"), f("a.test.ts", "g › two"), f("a.test.ts", "g › three"), f("b.test.ts", "g › one")]), { "a.test.ts › g › one": { says: "no news" } });
  } finally { rmSync(dir, { recursive: true, force: true }); }
});

test("the recorder: a call written down with its throw, once wrapped and no twice, and a name that is not there is said", () => {
  const dir = mkdtempSync(join(tmpdir(), "upstream-rec-"));
  try {
    writeFileSync(join(dir, "m.ts"), "export function add(a, b) { if (b < 0) throw new Error(\"no\"); return a + b; }\nexport function twice(a) { return add(a, a); }\n");
    writeFileSync(join(dir, "modules.json"), JSON.stringify({ "m.ts": ["add", "missing"], "gone.ts": ["x"] }));
    const run = () => spawnSync(process.execPath, [join(judge, "record.mjs"), join(dir, "modules.json"), `${dir}/`], { encoding: "utf8" }).stdout;
    const first = run();
    assert.match(first, /NOT A FUNCTION THERE m.ts#missing/);
    assert.match(first, /NOT THERE gone.ts/);
    assert.match(first, /wrapped 1/);
    const text = readFileSync(join(dir, "m.ts"), "utf8");
    run();
    assert.equal(readFileSync(join(dir, "m.ts"), "utf8"), text);
    assert.match(text, /function __o_add\(/);
    assert.match(text, /export const add: typeof __o_add/);
  } finally { rmSync(dir, { recursive: true, force: true }); }
});
test("every function of the list that has a projection has an adapter in Swift", () => {
  const swift = ["Work", "Run", "Agents", "Catalog", "Requests"].map((p) => readFileSync(join(judge, "swift", `${p}.swift`), "utf8")).join("\n");
  const text = readFileSync(join(judge, "compare.mjs"), "utf8");
  const projected = [...text.slice(text.indexOf("THEIRS = {"), text.indexOf("};", text.indexOf("THEIRS = {"))).matchAll(/([a-z]\w+): (?:\(|unmark|date|none|kind|cents|micro|said|o )/g)].map((m) => m[1]).filter((n) => Object.values(JSON.parse(readFileSync(join(judge, "modules.json"), "utf8"))).flat().includes(n));
  assert.ok(projected.length > 60, String(projected.length));
  assert.deepEqual(projected.filter((n) => !swift.includes(`"${n}"`)), []);
  assert.ok(existsSync(join(judge, "known.json")));
});
