// What can be run against ours is told from what cannot, with the reason.
import { test } from "node:test";
import assert from "node:assert/strict";
import { judgeCase } from "../lib/judge.mjs";
import { planted } from "./planted.mjs";

const MAP = { pieces: { "src/throttle.ts#wait": { piece: "wb" } } };
const judged = (files, path, title) => planted(files, { use: ({ reader, to }) => judgeCase(reader, to, path, title, MAP) }).used;
const file = (body, imports = "") => ({ "src/new.test.ts": `import { it, expect, vi } from "vitest";\nimport { wait } from "./throttle.js";\nimport { pack } from "./pack.js";\n${imports}${body}\n` });

test("a pure case of a function the bench has, through a helper of its file too", () => {
  assert.equal(judged({}, "src/throttle.test.ts", "wait › is zero with no streak").can, "bench");
  assert.deepEqual(judged({}, "src/throttle.test.ts", "wait › doubles for %i").pieces, ["wb"]);
});
test("a pure case of a function the bench has not", () => {
  const j = judged(file("it(\"packs\", () => { expect(pack(1).unit).toBe(\"ms\"); });"), "src/new.test.ts", "packs");
  assert.equal(j.can, "by hand");
  assert.deepEqual(j.calls, ["src/pack.ts#pack"]);
});
for (const [name, body, imports, why] of [
  ["a clock", "it(\"x\", () => { vi.useFakeTimers(); expect(wait(1)).toBe(1); });", "", "mocks or a clock of its own"],
  ["the disk", "it(\"x\", () => { readFileSync(\"a\"); expect(wait(1)).toBe(1); });", "import { readFileSync } from \"node:fs\";\n", "the disk or a process"],
  ["a database", "it(\"x\", () => { expect(wait(createDb())).toBe(1); });", "import { createDb } from \"@paperclipai/db\";\n", "a database"],
  ["HTTP", "it(\"x\", async () => { request(); expect(wait(1)).toBe(1); });", "import request from \"supertest\";\n", "HTTP"],
  ["modules replaced", "vi.mock(\"./pack.js\");\nit(\"x\", () => { expect(wait(1)).toBe(1); });", "", "modules replaced in its file"],
  ["nothing of theirs", "it(\"x\", () => { expect(1).toBe(1); });", "", "calls nothing of theirs that is imported"],
  ["set up around", "beforeEach(() => {});\nit(\"x\", () => { expect(wait(1)).toBe(1); });", "import { beforeEach } from \"vitest\";\n", "set up around each case"],
]) {
  test(`not run, because of ${name}`, () => {
    const j = judged(file(body, imports), "src/new.test.ts", "x");
    assert.equal(j.can, "no");
    assert.equal(j.why, why);
  });
}
test("an impure import another case uses does not count", () => {
  const j = judged(file("it(\"x\", () => { expect(wait(1)).toBe(2000); });\nit(\"y\", () => { readFileSync(\"a\"); });", "import { readFileSync } from \"node:fs\";\n"), "src/new.test.ts", "x");
  assert.equal(j.can, "bench");
});
