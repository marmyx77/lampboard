#!/usr/bin/env node
// Follows the project LampBoard ported pieces from (D282).
//
//   watch.mjs verify  --mirror DIR                 the register's hashes against the mirror
//   watch.mjs hash    --mirror DIR path#name       a hook for a register line, as JSON
//   watch.mjs case    --mirror DIR 'path › title'  a case for a register line, as JSON
//   watch.mjs follow  --mirror DIR [--from A] --to B [--per-commit] [--json FILE]
//   watch.mjs report  --json FILE [--triage FILE] [--dispositions FILE] [--out FILE]     for a person
//   watch.mjs judge   --mirror DIR --json FILE [--out FILE]   which cases can be run against ours
//   watch.mjs triage  --mirror DIR --json FILE [--facts FILE] [--proposals FILE] [--dispositions FILE] [--closed FILE] [--out FILE]   who reads what
//   watch.mjs advance --mirror DIR --json FILE --dispositions FILE       only with none open
//
// The mirror is a bare clone this tool only reads: it fetches nothing.
// Exit: 0 done, 1 something does not hold, 3 could not look.
import { readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { loadParser } from "./lib/parser.mjs";
import { Mirror } from "./lib/mirror.mjs";
import { Reader } from "./lib/snapshot.mjs";
import { readRegister } from "./lib/register.mjs";
import { beside, compare, followed, setupChanged } from "./lib/compare.mjs";
import { perCommit } from "./lib/commits.mjs";
import { judgeCase } from "./lib/judge.mjs";
import { hookFor, verify } from "./lib/verify.mjs";
import { reportText } from "./lib/report.mjs";
import { advance, readDispositions } from "./lib/advance.mjs";
import { closings, namedElsewhere, shown, triage } from "./lib/triage.mjs";

const here = dirname(fileURLToPath(import.meta.url));
const root = join(here, "..", "..");

function parseArgs(list) {
  const args = { _: [] };
  for (let i = 0; i < list.length; i += 1) {
    if (!list[i].startsWith("--")) args._.push(list[i]);
    else if (["per-commit", "quiet"].includes(list[i].slice(2))) args[list[i].slice(2)] = true;
    else { args[list[i].slice(2)] = list[i + 1]; i += 1; }
  }
  return args;
}

function cannotLook(message) { console.error(message); process.exit(3); }

function open(args) {
  const path = args.mirror ?? process.env.PAPERCLIP_MIRROR;
  if (!path) cannotLook("no mirror: --mirror DIR");
  try {
    const ts = loadParser();
    const mirror = new Mirror(path);
    const register = readRegister(args.register ?? join(root, "Ported/paperclip/register.jsonl"));
    if (!mirror.has(register.head.baseline)) cannotLook(`the mirror has not the baseline ${register.head.baseline.slice(0, 8)}`);
    return { mirror, register, reader: new Reader(ts, mirror) };
  } catch (error) { return cannotLook(error.message); }
}

// A large tree is read in one go rather than one object at a time.
function preload({ mirror, register }, ...commits) {
  const paths = new Set(register.lines.flatMap((l) => [...l.theirs.map((h) => h.path), ...l.cases.map((c) => c.file)]));
  for (const c of commits) mirror.load(c, [...paths]);
}

const commands = {
  verify(args) {
    const all = open(args);
    preload(all, all.mirror.resolve(all.register.head.baseline));
    const { out, looked } = verify(all.register, all.reader);
    for (const o of out.slice(0, 30)) console.log(o);
    if (out.length > 30) console.log(`and ${out.length - 30} more`);
    console.log(out.length ? `${out.length} of ${looked} hashes do not match` : `${looked} looked at, all match`);
    return out.length ? 1 : 0;
  },

  hash(args) {
    const { mirror, register, reader } = open(args);
    try { console.log(JSON.stringify(hookFor(reader, mirror.resolve(args.at ?? register.head.baseline), args._[0]))); return 0; }
    catch (error) { console.error(error.message); return 1; }
  },

  // One case of theirs for the register, as JSON: its title, its hash, its rows.
  case(args) {
    const { mirror, register, reader } = open(args);
    const [path, ...title] = args._[0].split(" › ");
    const found = reader.view(mirror.resolve(args.at ?? register.head.baseline), path)?.titled(title.join(" › "))[0];
    if (!found) { console.error(`${args._[0]}: no such case at the baseline`); return 1; }
    console.log(JSON.stringify({ file: path, title: found.title, hash: found.hash, ...(found.rows ? { rows: found.rows.map((r) => r.title) } : {}) }));
    return 0;
  },

  follow(args) {
    const all = open(args);
    const { mirror, register, reader } = all;
    const from = mirror.resolve(args.from ?? register.lines[0].lastLooked), to = mirror.resolve(args.to ?? "upstream");
    preload(all, from, to);
    const follow = followed(register, reader, from);
    const changes = mirror.changes(from, to);
    const findings = compare(register, reader, from, to, { changes, followed: follow });
    const setup = setupChanged(follow, reader, from, to, changes);
    const result = {
      from, to, at: mirror.git("log", "-1", "--format=%cI", to).trim(),
      commits: Number(mirror.git("rev-list", "--count", "--no-merges", `${from}..${to}`)),
      followed: { hooks: follow.hooks.length, cases: follow.cases.length, notThere: follow.missing.length },
      findings, setup, beside: beside(follow, reader, from, to, changes, findings), notes: releaseNotes(changes), blind: blindSpots(register, follow, reader, from),
    };
    const touching = mirror.touching(from, to);
    for (const f of findings) f.commits = commitsOf(touching, f);
    if (args["per-commit"]) {
      result.perCommit = perCommit(register, reader, from, to, (c, n) => {
        if (!args.quiet && n % 200 === 0) console.error(`${n} commits`);
      }).map((c) => ({ ...c, findings: c.findings.map((f) => ({ kind: f.kind, class: f.class, path: f.path, name: f.name, rows: f.rows, via: f.via, isNew: f.isNew })) }));
    }
    if (args.json) writeFileSync(args.json, JSON.stringify(result));
    const by = {};
    for (const f of findings) by[f.class] = (by[f.class] ?? 0) + 1;
    console.log(`${from.slice(0, 8)}..${to.slice(0, 8)}: ${result.commits} commits, ${findings.length} findings ${JSON.stringify(by)}, ${setup.length} test files whose helpers changed`);
    return 0;
  },

  report(args) {
    const text = reportText(JSON.parse(readFileSync(args.json, "utf8")), readRegister(args.register ?? join(root, "Ported/paperclip/register.jsonl")), readDispositions(args.dispositions), args.triage ? JSON.parse(readFileSync(args.triage, "utf8")) : null);
    if (args.out) writeFileSync(args.out, text); else console.log(text);
    return 0;
  },

  // Which of the changed and new cases can be run against ours, and which cannot and why.
  judge(args) {
    const { reader, register } = open(args);
    const result = JSON.parse(readFileSync(args.json, "utf8"));
    const map = JSON.parse(readFileSync(args.map ?? join(here, "judge-map.json"), "utf8"));
    const cases = result.findings.filter((f) => f.kind === "case" && f.class !== "gone" && f.class !== "moved only");
    const judged = cases.map((f) => {
      const [path, ...title] = f.to?.includes(" › ") ? f.to.split(" › ") : [f.to ?? f.path, f.name];
      return { ...judgeCase(reader, result.to, path, title.join(" › "), map), class: f.class, path, title: title.join(" › "), rows: f.rows, ours: oursOf(register, f) };
    });
    if (args.out) writeFileSync(args.out, JSON.stringify(judged));
    const by = {};
    for (const j of judged) { const k = j.can === "no" ? `no: ${j.why.replace(/imports .*/, "imports something else")}` : j.can; by[k] = (by[k] ?? 0) + 1; }
    console.log(JSON.stringify({ cases: judged.length, ...by }));
    return 0;
  },

  // What a fact closes, what an agent reads, what the person does.
  triage(args) {
    const { mirror, register } = open(args);
    const result = JSON.parse(readFileSync(args.json, "utf8"));
    const facts = args.facts ? JSON.parse(readFileSync(args.facts, "utf8")) : undefined;
    const list = triage(result, { facts, register, proposals: readDispositions(args.proposals), dispositions: readDispositions(args.dispositions), usedBy: namedElsewhere(mirror, mirror.resolve(result.from ?? result.A), mirror.resolve(result.to ?? result.B), result.findings) });
    if (args.closed) writeFileSync(args.closed, closings(list).map((d) => JSON.stringify(d)).join("\n") + "\n");
    if (args.out) writeFileSync(args.out, JSON.stringify(list));
    const by = {};
    for (const f of list) by[f.reader] = (by[f.reader] ?? 0) + 1;
    console.log(JSON.stringify({ findings: list.length, ...by, linesForThePerson: shown(list, "person", register).length, linesForTheAgent: shown(list, "agent", register).length }));
    return 0;
  },

  advance(args) {
    const all = open(args);
    const result = JSON.parse(readFileSync(args.json, "utf8"));
    const path = args.register ?? join(root, "Ported/paperclip/register.jsonl");
    const done = advance(all, result, args.changes ?? join(root, "Ported/paperclip/changes.jsonl"), path, readDispositions(args.dispositions));
    for (const o of done.open) console.log(`open: ${o}`);
    console.log(done.open.length ? `${done.open.length} open: lastLooked stays` : `lastLooked is ${result.to.slice(0, 8)}; ${done.written} changes kept`);
    return done.open.length ? 1 : 0;
  },
};

function commitsOf(touching, f) {
  const paths = new Set([f.path, f.to?.split(/#| › /)[0]].filter(Boolean));
  return [...new Set([...paths].flatMap((p) => touching.get(p) ?? []))].slice(0, 12);
}

const oursOf = (register, f) => [...new Set(register.lines.filter((l) => f.rows.includes(l.id)).flatMap((l) => l.ours.map((o) => `${o.path}#${o.symbol}`)))].slice(0, 6);

const releaseNotes = (changes) => changes.filter((c) => c.status !== "D" && /^releases\/.*\.md$/.test(c.path)).map((c) => c.path);

// What this tool knows it cannot see, counted on what is followed.
function blindSpots(register, follow, reader, commit) {
  let made = 0, loops = 0;
  for (const c of follow.cases) {
    const found = reader.view(commit, c.path)?.titled(c.title)[0];
    if (found && !found.literal) made += 1;
    if (found?.loop) loops += 1;
  }
  return { casesWithATitleMadeAtRunTime: made, casesInALoop: loops, notAtThisCommit: follow.missing.length };
}

const args = parseArgs(process.argv.slice(3));
const command = commands[process.argv[2]];
if (!command) { console.error("watch.mjs verify | hash | case | follow | report | judge | triage | advance"); process.exit(3); }
process.exitCode = command(args);
