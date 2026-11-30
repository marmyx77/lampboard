// Who reads a finding: a fact closes it, an agent proposes, the person decides.
import { test } from "node:test";
import assert from "node:assert/strict";
import { ENOUGH, closings, namedElsewhere, shown, triage } from "../lib/triage.mjs";
import { openFindings } from "../lib/advance.mjs";
import { reportText } from "../lib/report.mjs";

const REGISTER = { lines: [
  { id: "A", state: "delivered", how: "ported", cases: [{ file: "a.test.ts", of: [{ title: "took", became: "same" }, { title: "left", became: "later" }, { title: "no", became: "not-ported" }] }] },
  { id: "B", state: "to do", how: "later", cases: [] },
  { id: "C", state: "refused", how: "not-taken", why: "no tenants here", cases: [] },
  { id: "D", state: "refused", how: "not-taken", why: "no tenants here", cases: [] },
] };
const f = (o) => ({ kind: "declaration", class: "code changed", path: "a.ts", name: "wait", rows: ["A"], stand: "taken", to: null, via: null, ...o });
const c = (o) => f({ kind: "case", class: "new case", path: "a.test.ts", name: "fresh", isNew: true, ...o });
const one = (x, o = {}) => triage({ findings: [x] }, { register: REGISTER, ...o })[0];
const facts = (cases = {}, functions = {}) => ({ facts: { cases, functions } });

test("what tells nothing is nobody's", () => assert.deepEqual(triage({ findings: [f({ class: "moved only" })] }, { register: REGISTER }), []));
test("what was taken and changed is an agent's", () => assert.equal(one(f({})).reader, "agent"));
test("what cannot be read is the person's", () => assert.equal(one(f({ class: "cannot be read" })).reader, "person"));
test("what is not built is closed as later", () => {
  const said = one(f({ stand: "later", rows: ["B"], class: "later changed" }));
  assert.deepEqual([said.reader, said.as], ["closed", "later"]);
});
test("a refused thing is the person's", () => assert.equal(one(f({ class: "refused changed", stand: "refused", rows: ["C"] })).reader, "person"));
test("a case left out of a row we have is no refused thing", () => {
  assert.equal(one(c({ class: "refused changed", stand: "refused", isNew: undefined, name: "no" })).reader, "closed");
  assert.equal(one(c({ class: "refused changed", stand: "refused" })).reader, "agent");
});

test("an expectation that changed is the person's, unless ours holds it by a fact", () => {
  const x = c({ class: "expectation changed", name: "took", isNew: undefined });
  assert.equal(one(x).reader, "person");
  assert.equal(one(x, facts({ "a.test.ts › took": { says: "same", calls: 2 } })).reader, "closed");
});
test("an expectation of a case we did not take is closed", () => {
  assert.equal(one(c({ class: "expectation changed", name: "no", isNew: undefined })).reader, "closed");
  assert.equal(one(c({ class: "expectation changed", name: "left", isNew: undefined })).as, "later");
});
test("a new case: the same is closed, another answer is the person's, no fact is an agent's", () => {
  assert.equal(one(c({})).reader, "agent");
  assert.equal(one(c({}), facts({ "a.test.ts › fresh": { says: "same", calls: 1 } })).reader, "closed");
  assert.equal(one(c({}), facts({ "a.test.ts › fresh": { says: "no news" } })).reader, "closed");
  const said = one(c({}), facts({ "a.test.ts › fresh": { says: "differs", how: "wait answers 1, theirs 2" } }));
  assert.deepEqual([said.reader, /we now differ: wait answers 1/.test(said.why)], ["person", true]);
});
test("an expectation that changed is not closed by old code that passes", () => {
  assert.equal(one(c({ class: "expectation changed", name: "took", isNew: undefined }), facts({ "a.test.ts › took": { says: "no news" } })).reader, "person");
});
test("a changed function is closed on enough inputs, and on no fewer", () => {
  assert.equal(one(f({}), facts({}, { "a.ts#wait": { says: "same", inputs: ENOUGH } })).reader, "closed");
  assert.equal(one(f({}), facts({}, { "a.ts#wait": { says: "same", inputs: ENOUGH - 1 } })).reader, "agent");
  assert.equal(one(f({}), facts({}, { "a.ts#wait": { says: "differs", inputs: 9, differ: 1 } })).reader, "person");
});

test("something new: an inner piece is closed, a route is the person's, the rest an agent's", () => {
  const n = f({ class: "new near", name: "helper", isNew: true });
  assert.equal(one(n, { usedBy: new Set() }).reader, "agent", "nothing else of its file is read");
  assert.deepEqual(triage({ findings: [n, f({})] }, { register: REGISTER, usedBy: new Set() }).map((x) => x.reader), ["closed", "agent"]);
  assert.deepEqual(triage({ findings: [n, f({ path: "other.ts" })] }, { register: REGISTER, usedBy: new Set() }).map((x) => x.reader), ["agent", "agent"]);
  assert.deepEqual(triage({ findings: [n, f({})] }, { register: REGISTER, usedBy: new Set(["a.ts#helper"]) }).map((x) => x.reader), ["agent", "agent"]);
  assert.equal(one(n, { usedBy: new Set(["a.ts#helper"]) }).reader, "agent");
  assert.equal(one(n).reader, "agent");
  assert.equal(one({ ...n, name: "routes.POST /x" }, { usedBy: new Set() }).reader, "person");
  assert.equal(one({ ...n, kind: "file", rows: [] }, { usedBy: new Set(["a.ts#helper"]) }).reader, "agent");
});
test("a name counts when the code of another changed file has it, and not a test", () => {
  const files = { "a.ts": "helper", "b.ts": "use(helper)", "c.test.ts": "other" };
  const mirror = { changes: () => Object.keys(files).map((path) => ({ status: "M", path })), load() {}, text: (_, p) => files[p] };
  const fresh = [f({ class: "new near", name: "helper" }), f({ class: "new near", name: "other" }), f({ class: "new near", name: "svc.helper", path: "b.ts" })];
  assert.deepEqual([...namedElsewhere(mirror, "x", "y", fresh)].sort(), ["a.ts#helper", "b.ts#svc.helper"]);
});

test("an agent closes what is its own to read, with a reason, and raises the rest", () => {
  assert.deepEqual([one(f({}), { proposals: [{ path: "a.ts", proposal: "no-effect", why: "renamed inside" }] })].map((x) => [x.reader, x.by])[0], ["closed", "an agent"]);
  assert.equal(one(f({}), { proposals: [{ path: "a.ts", proposal: "no-effect", why: " " }] }).reader, "agent");
  assert.equal(one(f({}), { proposals: [{ path: "a.ts", proposal: "take", why: "a fix" }] }).reader, "person");
  assert.equal(one(f({}), { proposals: [{ path: "a.ts", proposal: "whatever", why: "x" }] }).reader, "agent");
  assert.equal(one(c({ class: "expectation changed", name: "took", isNew: undefined }), { proposals: [{ path: "a.test.ts", proposal: "no-effect", why: "x" }] }).reader, "person");
});
test("what was closed is opened again by a line, and read by somebody", () => {
  const x = f({ stand: "later", rows: ["B"], class: "later changed" });
  assert.equal(one(x, { dispositions: [{ path: "a.ts", name: "wait", reopen: true }] }).reader, "agent");
  assert.equal(one(x, { dispositions: [{ path: "a.ts", name: "another", reopen: true }] }).reader, "closed");
});
test("what was decided is not asked again", () => assert.equal(one(f({}), { dispositions: [{ path: "a.ts", disposition: "take", why: "w" }] }).reader, "decided"));

test("what we refused is one line, with its reasons", () => {
  const list = triage({ findings: ["C", "D"].map((r) => f({ class: "refused changed", stand: "refused", rows: [r], path: `${r}.ts` })) }, { register: REGISTER });
  const lines = shown(list, "person", REGISTER);
  assert.equal(lines.length, 1);
  assert.match(lines[0].why, /no tenants here/);
});
test("what facts closed are dispositions that advance reads", () => {
  const result = { findings: [f({ stand: "later", rows: ["B"], class: "later changed" })] };
  const done = closings(triage(result, { register: REGISTER }));
  assert.deepEqual([done[0].disposition, done[0].by], ["later", "a fact"]);
  assert.deepEqual(openFindings(result, done), []);
  assert.equal(openFindings(result, []).length, 1);
});
test("the report says who reads first, and what was closed by what", () => {
  const result = { from: "a".repeat(40), to: "b".repeat(40), at: "2026-01-01T00:00", commits: 1, followed: { hooks: 1, cases: 1 }, findings: [f({}), f({ stand: "later", rows: ["B"], class: "later changed", name: "z" })], notes: [], setup: [], blind: {} };
  const text = reportText(result, REGISTER, [], triage(result, { register: REGISTER }));
  assert.match(text, /## For the person \(0 lines, 0 findings\)[\s\S]*## For an agent to propose \(1 lines, 1 findings\)[\s\S]*## Closed \(1\)[\s\S]*1 by a fact: we have not built it/);
});
