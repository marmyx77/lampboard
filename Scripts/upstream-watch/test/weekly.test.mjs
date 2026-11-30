// The weekly look, on a planted mirror with a lampd that only writes down what it is told.
import { test } from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { edit, planted } from "./planted.mjs";

const here = dirname(fileURLToPath(import.meta.url));
const repo = join(here, "..", "..", "..");
const script = join(repo, "deploy/upstream-watch/upstream-watch.sh");
const skip = existsSync(script) ? false : "not in a whole checkout";

// A repository with the base, and the register made on it; then a change on top.
function rehearse(change, { times = 1, env = {} } = {}) {
  const dir = mkdtempSync(join(tmpdir(), "upstream-weekly-"));
  try {
    const out = {};
    planted(change, { use: ({ register, reader }) => {
      register.head = { ...register.head, rows: register.lines.length };
      writeFileSync(join(dir, "register.jsonl"), [register.head, ...register.lines].map((l) => JSON.stringify(l)).join("\n") + "\n");
      writeFileSync(join(dir, "lampd"), `#!/bin/bash\nprintf '%s\\n' "$*" >> "${dir}/told"\n`);
      chmodSync(join(dir, "lampd"), 0o755);
      mkdirSync(join(dir, "state"));
      for (let i = 0; i < times; i += 1) {
        out.run = spawnSync("bash", [script], { encoding: "utf8", env: { ...process.env, UPSTREAM_REPO: repo, UPSTREAM_MIRROR: reader.mirror.path, UPSTREAM_STATE: join(dir, "state"), UPSTREAM_REGISTER: join(dir, "register.jsonl"), UPSTREAM_OFFLINE: "1", LAMPD: join(dir, "lampd"), ...env } });
      }
    } });
    out.told = existsSync(join(dir, "told")) ? readFileSync(join(dir, "told"), "utf8").trim().split("\n") : [];
    out.log = existsSync(join(dir, "state/log")) ? readFileSync(join(dir, "state/log"), "utf8") : "";
    return out;
  } finally { rmSync(dir, { recursive: true, force: true }); }
}

test("nothing changed: no item", { skip }, () => {
  const { run, told } = rehearse({ "src/elsewhere/x.ts": "export const a = 1;\n" });
  assert.equal(run.status, 0, run.stderr);
  assert.deepEqual(told, []);
});

test("what we left for later changed: closed with its reason, no item", { skip }, () => {
  const { run, told, log } = rehearse(edit("src/later.ts", "a - 1", "a - 2"));
  assert.equal(run.status, 0, run.stderr);
  assert.deepEqual(told, []);
  assert.match(log, /0 for the person, 0 for an agent to read, 1 findings closed/);
});

test("a refused thing changed: the person's, one item", { skip }, () => {
  const { run, told } = rehearse(edit("src/refused.ts", "-tenant", "-x"));
  assert.equal(run.status, 0, run.stderr);
  assert.equal(told.length, 1);
  assert.match(told[0], /--title Paperclip: 1 for you, 0 for an agent to read/);
});

test("what was taken changed: one item, and the same one the week after", { skip }, () => {
  const { run, told } = rehearse(edit("src/throttle.ts", "streak < 1", "streak < 2"), { times: 2 });
  assert.equal(run.status, 0, run.stderr);
  assert.equal(told.length, 2);
  for (const line of told) {
    assert.match(line, /item new --kind question --project lampboard --identity paperclip-upstream --title Paperclip: 0 for you, 1 for an agent to read/);
    assert.match(line, /--recommended leave --deadline \+6d/);
  }
});

test("a mirror that is not there: said, not green, and an item only after two weeks", { skip }, () => {
  const { run, told, log } = rehearse({}, { env: { UPSTREAM_REF: "nowhere" } });
  assert.equal(run.status, 3);
  assert.match(log, /not looked: the mirror has no nowhere/);
  assert.equal(told.length, 1);
  assert.match(told[0], /Paperclip has not been looked at/);
});

test("a register that does not match its baseline is not followed", { skip }, () => {
  const { run, log } = rehearse(edit("src/throttle.ts", "streak < 1", "streak < 2"), { env: { UPSTREAM_REGISTER: join(repo, "Ported/paperclip/register.jsonl") } });
  assert.equal(run.status, 3);
  assert.match(log, /not looked/);
});

