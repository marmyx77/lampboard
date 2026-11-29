// Each class of change, produced on purpose, is found and called by its name.
import { test } from "node:test";
import assert from "node:assert/strict";
import { beside, compare, followed } from "../lib/compare.mjs";
import { BASE, edit, planted, said } from "./planted.mjs";

const found = (name, change, expected, check) => test(name, () => {
  const { findings } = planted(change);
  assert.deepEqual(said(findings), [...expected].sort());
  if (check) check(findings);
});

found("a function's rule", edit("src/throttle.ts", "streak < 1", "streak < 2"), ["code changed: src/throttle.ts#wait"],
  (f) => assert.deepEqual(f[0].rows, ["T-A1"]));
found("a constant hooked", edit("src/throttle.ts", "LIMIT = 3", "LIMIT = 4"), ["code changed: src/throttle.ts#LIMIT"]);
found("a private helper it leans on", edit("src/throttle.ts", "n * 2", "n * 3"), ["code changed: src/throttle.ts#wait"], (f) => assert.equal(f[0].via, "helper"));
found("a private constant it leans on", edit("src/throttle.ts", "BASE_MS = 1000", "BASE_MS = 2000"), ["code changed: src/throttle.ts#wait"], (f) => assert.equal(f[0].via, "BASE_MS"));
found("a method of a class", edit("src/throttle.ts", "x > 1", "x > 2"), ["code changed: src/throttle.ts#Gate.check"]);
found("an interface", edit("src/throttle.ts", "count?: number", "count: number"), ["type changed: src/throttle.ts#Shape"]);
found("the type of a field", edit("src/throttle.ts", "name: string;", "name: number;"), ["type changed: src/throttle.ts#Shape"]);
found("an operator", edit("src/throttle.ts", "this.open && x", "this.open || x"), ["code changed: src/throttle.ts#Gate.check"]);
found("a property's name", edit("src/pack.ts", "{ ms, unit }", "{ ms, name: unit }"), ["code changed: src/pack.ts#pack"]);
found("a word of a page", edit("src/Card.tsx", "Waiting", "Waiting for you"), ["code changed: src/Card.tsx#Card"]);
found("an attribute of a page that does something", edit("src/Card.tsx", "id=\"x\"", "id=\"y\""), ["code changed: src/Card.tsx#Card"]);
found("a default export", edit("src/throttle.ts", "return x + 1", "return x + 2"), ["code changed: src/throttle.ts#default"]);
found("a method of what a factory returns, whole and in part", edit("src/service.ts", "if (row.closed) throw new Error(\"closed\");", "if (row.closed && !patch.force) throw new Error(\"closed\");"),
  ["code changed: src/service.ts#makeService.update"], (f) => assert.deepEqual(f[0].rows, ["T-A2", "T-P1"]));
found("outside the part, the part is quiet", edit("src/service.ts", "await db.set(id, { ...row, ...patch });", "await db.set(id, { ...patch });"),
  ["code changed: src/service.ts#makeService.update"], (f) => assert.deepEqual(f[0].rows, ["T-A2"]));
found("what is told to a person is no plumbing", edit("src/service.ts", "logger.info(\"updated\");", "await notifyPerson(id);"), ["code changed: src/service.ts#makeService.update"]);
found("a route", edit("src/routes.ts", "svc.update(\"a\", req.body)", "svc.update(\"b\", req.body)"), ["code changed: src/routes.ts#routes.POST /things"]);
found("the other of two of the same name", edit("src/twice.ts", "() => 2", "() => 3"), []);
found("the hooked one of two of the same name", edit("src/twice.ts", "() => 1", "() => 3"), ["code changed: src/twice.ts#one.value"]);
found("the hooked one of two taken away, its homonym left", edit("src/twice.ts", "const value = () => 1; return value();", "return 1;"), ["gone: src/twice.ts#one.value"]);
found("a section of a text", edit("docs/manual.md", "Ask once, with a key.", "Ask once, with a key and a date."), ["code changed: docs/manual.md#Asking"]);
found("a refused thing", edit("src/refused.ts", "-tenant", "-company"), ["refused changed: src/refused.ts#multiTenant"]);
found("a thing left for later", edit("src/later.ts", "a - 1", "a - 2"), ["later changed: src/later.ts#notYet"]);

// ── moved, renamed, split, gone ─────────────────────────────────────────────────

const moved = BASE["src/throttle.ts"];
found("a file renamed", { "src/throttle.ts": null, "src/brake.ts": moved }, [
  "moved only: src/throttle.ts#Gate.check", "moved only: src/throttle.ts#LIMIT", "moved only: src/throttle.ts#Shape", "moved only: src/throttle.ts#default", "moved only: src/throttle.ts#wait"]);
found("a file renamed and a rule changed", { "src/throttle.ts": null, "src/brake.ts": moved.replace("streak < 1", "streak < 2") }, [
  "code changed: src/throttle.ts#wait", "moved only: src/throttle.ts#Gate.check", "moved only: src/throttle.ts#LIMIT", "moved only: src/throttle.ts#Shape", "moved only: src/throttle.ts#default"]);
const body = moved.slice(moved.indexOf("export function wait"), moved.indexOf("export class"));
found("a function moved to a new file", { "src/throttle.ts": moved.replace(body, ""), "src/wait.ts": `const BASE_MS = 1000;\nconst helper = (n: number) => n * 2;\n${body}` },
  ["moved only: src/throttle.ts#wait"], (f) => assert.equal(f[0].to, "src/wait.ts#wait"));
found("a function moved and changed, by its name", { "src/later.ts": "export const other = 1;\n", "src/moved.ts": "export function notYet(a: number) { return a - 2; }\n" },
  ["later changed: src/later.ts#notYet", "new near: src/later.ts#other"], (f) => assert.equal(f[0].to, "src/moved.ts#notYet"));
found("a short name moved and changed is gone, not guessed", { "src/throttle.ts": moved.replace(body, ""), "src/wait.ts": `const BASE_MS = 1000;\nconst helper = (n: number) => n * 2;\n${body.replace("60000", "90000")}` },
  ["gone: src/throttle.ts#wait", "new near: src/wait.ts#wait"]);
found("a thing moved and written over more lines is the same thing", { "src/later.ts": "export const other = 1;\n", "src/moved.ts": "export function notYet(\n  a: number,\n) {\n  // less\n  // one\n  return (\n    a - 1\n  );\n}\n" },
  ["moved only: src/later.ts#notYet", "new near: src/later.ts#other"]);
found("a thing of the same name elsewhere in the tree is another thing", { "src/later.ts": "export const other = 1;\n", "web/app/page/parts/moved.ts": "export function notYet(a: number) { return a - 2; }\n" },
  ["gone: src/later.ts#notYet", "new near: src/later.ts#other"]);
found("a factory's method split into a file of its own", {
  "src/service.ts": BASE["src/service.ts"].replace(/    async update[\s\S]*?\n    },\n/, "    update: updateThing(db),\n"),
  "src/update-thing.ts": "export const updateThing = (db: any) => ({ async update(id: string, patch: any) {\n      const row = await db.get(id);\n      if (!row) throw new Error(\"not found\");\n      if (row.closed) throw new Error(\"closed\");\n      await db.set(id, { ...row, ...patch });\n      return row;\n    } });\n",
}, ["code changed: src/service.ts#makeService.update", "new near: src/update-thing.ts#updateThing"]);
found("a function renamed in its file", edit("src/throttle.ts", "export function wait(", "export function waitFor("), ["moved only: src/throttle.ts#wait"], (f) => assert.equal(f[0].to, "src/throttle.ts#waitFor"));
found("a function taken away", { "src/throttle.ts": moved.replace(body, "") }, ["gone: src/throttle.ts#wait"]);
found("a file taken away", { "src/later.ts": null }, ["gone: src/later.ts#notYet"]);
found("a new export beside", { "src/throttle.ts": `${moved}export function afterwards() { return "a new thing"; }\n` }, ["new near: src/throttle.ts#afterwards"]);
found("a new file in a folder we follow", { "src/extra.ts": "export function extra() { return 1; }\n" }, ["new near: src/extra.ts#extra"]);
found("what this parser cannot read", edit("src/later.ts", "{ return a - 1; }", "{ return a - 1; } export ]"), ["cannot be read: src/later.ts#2 syntax errors for this parser"]);

// ── overloads ───────────────────────────────────────────────────────────────────

test("an overload added is not a change of what is done; the implementation is", () => {
  const base = { "src/later.ts": "export function notYet(a: number): number;\nexport function notYet(a: string): string;\nexport function notYet(a: any): any { return a - 1; }\n" };
  const quiet = planted({ "src/later.ts": base["src/later.ts"].replace("export function notYet(a: any)", "export function notYet(a: boolean): boolean;\nexport function notYet(a: any)") }, { base });
  assert.deepEqual(said(quiet.findings), []);
  const loud = planted({ "src/later.ts": base["src/later.ts"].replace("a - 1", "a - 2") }, { base });
  assert.deepEqual(said(loud.findings), ["later changed: src/later.ts#notYet"]);
});

// ── cases ───────────────────────────────────────────────────────────────────────

const T = "src/throttle.test.ts";
found("an expectation", edit(T, "toBe(0)", "toBe(1)"), [`expectation changed: ${T} › wait › is zero with no streak`]);
found("a case set up otherwise that expects the same", edit("src/table.test.ts", "{ id: \"a\" }", "{ id: \"b\" }"), ["set up otherwise: src/table.test.ts › pack › is staged"]);
found("a staged case that expects something else", edit("src/table.test.ts", "expect(pack(1).unit).toBe(\"ms\")", "expect(pack(1).unit).toBe(\"s\")"), ["expectation changed: src/table.test.ts › pack › is staged"]);
found("a case that only calls is what it calls with", edit(T, "it(\"has an inline table\", () => { expect", "it(\"has an inline table\", () => { wait(1); expect"), [`expectation changed: ${T} › wait › has an inline table`]);
found("a table named above a case", edit(T, "[2, 4000]", "[2, 4001]"), [`expectation changed: ${T} › wait › doubles for %i`]);
found("the values of a loop of cases", edit(T, "of [4, 5]", "of [4, 5, 6]"), [`expectation changed: ${T} › wait › stays under the cap at \${s}`]);
found("a new case", edit(T, "  it(\"has an inline", "  it(\"is new\", () => { expect(wait(9)).toBe(60000); });\n  it(\"has an inline"), [`new case: ${T} › wait › is new`]);
found("a case taken away", edit(T, "  it(\"has an inline table\", () => { expect(wait(3)).toBe(8000); });\n", ""), [`gone: ${T} › wait › has an inline table`]);
found("a case renamed", edit(T, "has an inline table", "waits eight seconds at three"), [`moved only: ${T} › wait › has an inline table`]);
found("a case switched off", edit(T, "it(\"has an inline", "it.skip(\"has an inline"), [`expectation changed: ${T} › wait › has an inline table`]);
found("a case moved to another file", { [T]: BASE[T].replace("  it(\"has an inline table\", () => { expect(wait(3)).toBe(8000); });\n", ""), "src/more.test.ts": "import { describe, it, expect } from \"vitest\";\ndescribe(\"wait\", () => { it(\"has an inline table\", () => { expect(wait(3)).toBe(8000); }); });\n" },
  [`moved only: ${T} › wait › has an inline table`]);
found("a describe renamed", { [T]: BASE[T].replace("describe(\"wait\"", "describe(\"waiting\"") }, [
  "doubles for %i", "has an inline table", "is zero with no streak", "stays under the cap at ${s}"].map((t) => `moved only: ${T} › wait › ${t}`));
found("a refused case", edit("src/refused.test.ts", "toBe(1)", "toBe(2)"), ["refused changed: src/refused.test.ts › talks to several people"]);
found("a new case beside refused ones", { "src/refused.test.ts": `${BASE["src/refused.test.ts"]}it("talks to more", () => { expect(2).toBe(2); });\n` }, ["refused changed: src/refused.test.ts › talks to more"]);
found("a test file born for a file we follow", { "src/service.test.ts": "import { it, expect } from \"vitest\";\nit(\"updates\", () => { expect(1).toBe(1); });\n" }, ["new case: src/service.test.ts#1 cases in a new file"]);

const TB = "src/table.test.ts";
found("one row of a loop's table, told by its name", edit(TB, "ms: 2000", "ms: 3000"), [`expectation changed: ${TB} › pack › packs: \${row.name}`], (f) => assert.deepEqual(f[0].table, ["changed: pack › packs: two"]));
found("a row added to a table of names", edit(TB, "{ name: \"b\", ms: 2 }", "{ name: \"b\", ms: 2 }, { name: \"c\", ms: 3 }"), [`expectation changed: ${TB} › pack › by name $name`], (f) => assert.deepEqual(f[0].table, ["new: pack › by name c"]));
found("a row taken from a table by place", edit(TB, ", [\"y\", 2]", ""), [`expectation changed: ${TB} › pack › by place %s`], (f) => assert.deepEqual(f[0].table, ["gone: pack › by place y"]));

test("the rows of a table are its titles, where they are all literals", () => {
  const { used } = planted({}, { use: ({ reader, from }) => reader.view(from, TB).cases.map((c) => c.rows?.map((r) => r.title) ?? null) });
  assert.deepEqual(used, [null, ["pack › packs: one second", "pack › packs: two"], ["pack › by name a", "pack › by name b"], ["pack › again › inside its own"], ["pack › by place x", "pack › by place y"]]);
});

test("a helper of the cases is told apart from them", () => {
  const { findings, setup } = planted(edit(T, "expect(wait(s)).toBe(ms)", "expect(wait(s)).toBeLessThan(ms)"));
  assert.deepEqual(said(findings), []);
  assert.deepEqual(setup.map((s) => s.path), [T]);
});

test("what changed beside is listed and is not a finding; what is hooked is not listed twice", () => {
  const { findings, beside } = planted({ ...edit("src/service.ts", "db.del(id)", "db.remove(id)"), ...edit("src/throttle.ts", "streak < 1", "streak < 2") });
  assert.deepEqual(said(findings), ["code changed: src/throttle.ts#wait"]);
  assert.deepEqual(beside.functions.map((b) => [b.path, b.names]), [["src/service.ts", ["makeService.remove"]]]);
});

found("a function born inside a factory we follow", edit("src/service.ts", "  return {\n    list,", "  async function drain() { return db.drain(); }\n  return {\n    list, drain,"),
  ["new near: src/service.ts#makeService.drain"]);

test("a declaration followed in part is listed when it changed elsewhere", () => {
  const { used } = planted(edit("src/service.ts", "if (!row) throw", "if (!row && id) throw"), { use: ({ reader, register, from, to }) => {
    const only = { ...register, lines: register.lines.filter((l) => l.id === "T-P1") };
    only.lines[0].theirs[0].parts = [only.lines[0].theirs[0].parts.at(-1)];
    const changes = reader.mirror.changes(from, to), follow = followed(only, reader, from);
    const findings = compare(only, reader, from, to, { changes, followed: follow });
    return { findings: said(findings), beside: beside(follow, reader, from, to, changes, findings).functions.map((b) => b.names) };
  } });
  assert.deepEqual(used, { findings: [], beside: [["makeService.update"]] });
});
