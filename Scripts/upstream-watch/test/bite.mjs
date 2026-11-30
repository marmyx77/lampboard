#!/usr/bin/env node
// Breaks this tool on purpose, one fault at a time, and fails if its tests stay green.
import { spawn } from "node:child_process";
import { cpSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const here = join(dirname(fileURLToPath(import.meta.url)), "..");
const FAULTS = [
  ["every declaration has the same hash", "lib/canon.mjs", "createHash(\"sha1\").update(text)", "createHash(\"sha1\").update(\"\")"],
  ["locals are compared by name", "lib/canon.mjs", "if (found) { found.id ||= (next += 1); return `$${found.id}`; }", ""],
  ["types on values are compared", "lib/canon.mjs", "if (!typesMatter) {", "if (false) {"],
  ["interfaces are not compared", "lib/canon.mjs", "const typesMatter = ts.isInterfaceDeclaration(root)", "const typesMatter = false && ts.isInterfaceDeclaration(root)"],
  ["literals are not compared", "lib/canon.mjs", "if (ts.isNumericLiteral(n) || ts.isBigIntLiteral(n)) return out.push(n.text);", "if (ts.isNumericLiteral(n)) return out.push(\"0\");"],
  ["operators are not compared", "lib/canon.mjs", "open(n);\n    emitInside(n);", "if (n.kind === K.AmpersandAmpersandToken || n.kind === K.BarBarToken) return;\n    open(n);\n    emitInside(n);"],
  ["parentheses are compared", "lib/canon.mjs", "if (ts.isParenthesizedExpression(n) || ", "if ("],
  ["log lines are compared", "lib/canon.mjs", "if (n !== root && isPlumbing(ts, n)) return;", ""],
  ["every notification is plumbing", "lib/canon.mjs", " && Boolean(first) && ts.isIdentifier(first) && /^(tx|db|txDb|dbOrTx|executor)$/.test(first.text);", ";"],
  ["a fixture is an expectation", "lib/compare.mjs", "if (gone.every((o) => o.asserts && fresh.some((n) => n.asserts === o.asserts)))", "if (false)"],
  ["no expectation is ever read", "lib/cases.mjs", "{ out.push(canonical(ts, x)); return; }", "return;"],
  ["a pure case may be called otherwise", "lib/cases.mjs", "if (!staged || !out.length) return null;", ""],
  ["a type is code", "lib/compare.mjs", "if (fresh.length && gone.every(isType))", "if (false)"],
  ["what is told and not asked holds everything", "lib/advance.mjs", "!QUIET.has(f.class) && !disposition(list, f)", "!disposition(list, f)"],
  ["classes and styles are compared", "lib/canon.mjs", "if (ts.isJsxAttribute(n) && LOOKS.has(n.name.getText())) return;", ""],
  ["the words of a page are not compared", "lib/canon.mjs", "if (text) out.push(JSON.stringify(text));", ""],
  ["a shorthand is not its long form", "lib/canon.mjs", "if (ts.isShorthandPropertyAssignment(n)) {", "if (false) {"],
  ["a name has one declaration", "lib/compare.mjs", "const own = old.filter((d) => d.hash === hook.hash);", "const own = old.slice(-1);"],
  ["default exports have no name", "lib/declarations.mjs", "return n.name ? n.name.text : \"default\";", "return n.name ? n.name.text : null;"],
  ["routes have no name", "lib/declarations.mjs", "if (ts.isCallExpression(n)) return routeName(ts, n);", ""],
  ["overloads are declarations", "lib/declarations.mjs", "if (!isOverload(ts, node)) add(node, inside, name);", "add(node, inside, name);"],
  ["helpers are not followed", "lib/compare.mjs", "if (fresh.has(name) && fresh.get(name) !== hash) return name;", ""],
  ["renames of files are not read", "lib/mirror.mjs", "\"-M40%\", ", "\"--no-renames\", "],
  ["a moved thing is gone", "lib/compare.mjs", "if (exact) return { exact: true, to: `${exact.path}#${exact.name}` };", ""],
  ["a moved and changed thing is gone", "lib/compare.mjs", "return named.length === 1 ? { exact: this.#hash(\"declarations\", named[0]) === gone[0].hash, to: `${named[0].path}#${named[0].name}` } : null;", "return null;"],
  ["a short name is guessed", "lib/compare.mjs", " && last.length > 5 && near(f.path, home));", " && near(f.path, home));"],
  ["a name is looked for in the whole tree", "lib/compare.mjs", " && last.length > 5 && near(f.path, home));", " && last.length > 5);"],
  ["a thing over other lines has changed", "lib/compare.mjs", "exact: this.#hash(\"declarations\", named[0]) === gone[0].hash", "exact: false"],
  ["a moved thing is looked for at another size", "lib/compare.mjs", "const size = gone.end - gone.start, room", "const size = gone.end - gone.start + 40, room"],
  ["a moved case is gone", "lib/compare.mjs", "if (exact) return { exact: true, to: `${exact.path} › ${exact.name}` };", ""],
  ["a part is the whole", "lib/compare.mjs", "return hook.parts.every((p) => pieces.has(p) || !had.has(p)) ? onlyMoved(moved) : { class: CHANGED[stand], ...moved };", "return onlyMoved(moved);"],
  ["new cases are not looked for", "lib/compare.mjs", "if (isTest(change.path)) newCases(", "if (isTest(change.path)) (() => {})("],
  ["new exports are not looked for", "lib/compare.mjs", "else newDeclarations(", "else (() => {})("],
  ["what changed beside is not listed", "lib/compare.mjs", "if (names.length) out.functions.push(", "if (false) out.functions.push("],
  ["a function born in a factory is not new", "lib/compare.mjs", "(d.depth === 2 && isFunction(reader.ts, d))", "false"],
  ["generated files are read as code", "lib/compare.mjs", "if (isGenerated(change.path, view?.text ?? \"\")) continue;", ""],
  ["what was refused is called taken", "lib/register.mjs", "if (line.how === \"not-taken\") return \"refused\";", ""],
  ["what is for later is called taken", "lib/register.mjs", ": \"later\";", ": \"taken\";"],
  ["tables of cases are not part of them", "lib/cases.mjs", "const parts = [...tables, ...loops.map((l) => l.over)].map(tableText);", "const parts = [];"],
  ["a named table is not looked up", "lib/cases.mjs", "if (!ts.isArrayLiteralExpression(e)) look(e);", ""],
  ["rows of a table are not told apart", "lib/compare.mjs", "...moved, ...rowsChanged(gone[0], fresh[0]) }", "...moved }"],
  ["a row's title is not read", "lib/cases.mjs", "return ok && out !== t.text ? out : null;", "return null;"],
  ["a loop's title is not read", "lib/cases.mjs", "if (!ts.isTemplateExpression(first)) return value(first);", "return null;"],
  ["a case switched off is the same case", "lib/cases.mjs", "...r.modifiers.filter((m) => m === \"skip\" || m === \"todo\"), ", ""],
  ["a case's title is its last word", "lib/cases.mjs", "title: here.join(SEPARATOR)", "title: t.text"],
  ["syntax errors are not said", "lib/compare.mjs", "if (view?.unreadable) add(", "if (false) add("],
  ["helpers of cases are not told apart", "lib/snapshot.mjs", "this._setup = digest(out.sort().join(\"\\n\"));", "this._setup = \"\";"],
  ["sections run to the end of the text", "lib/parts.mjs", "const end = next ? next.start - 1 : lines.length;", "const end = lines.length;"],
  ["lastLooked goes on with something open", "lib/advance.mjs", "if (open.length) return {", "if (false) return {"],
  ["a disposition needs no reason", "lib/advance.mjs", " && said.why?.trim()", ""],
  ["hashes are kept old", "lib/advance.mjs", "hash: hookFor(reader, result.to, `${path}#${decl}`).hash }", "hash: hook.hash }"],
  ["what is taken is not left open", "lib/advance.mjs", "if (taken.length) line.open", "if (false) line.open"],
  ["verify looks at no hash", "lib/verify.mjs", "!found.some((d) => d.hash === hook.hash)", "false"],
  ["a mocked case is pure", "lib/judge.mjs", "if (used.has(\"vi\") || used.has(\"jest\"))", "if (false)"],
  ["the disk is pure", "lib/judge.mjs", "if (!from || HARMLESS.test(from)", "if (!from || true || HARMLESS.test(from)"],
  ["the helpers a case calls are not read", "lib/judge.mjs", "nodes.push(top.get(n.text)); visit(top.get(n.text));", ""],
  ["three dots stand for anything", "lib/register.mjs", "return fits.length === 1 ? fits[0] : null;", "return fits[0] ?? null;"],
  ["what is not built is read", "lib/triage.mjs", "if (f.stand === \"later\") return closed", "if (false) return closed"],
  ["a refused thing is closed", "lib/triage.mjs", "if (f.rows.some((r) => ours.refused.has(r))) return person", "if (false) return person"],
  ["a case left out is a refused thing", "lib/triage.mjs", "if (f.rows.some((r) => ours.refused.has(r))) return person", "return person"],
  ["«we now differ» goes to an agent", "lib/triage.mjs", "if (fact?.says === \"differs\") return person(`we now differ: ${fact.how", "if (false) return person(`we now differ: ${fact.how"],
  ["an expectation that changed is an agent's", "lib/triage.mjs", "if (f.class === \"expectation changed\") return person(", "if (false) return person("],
  ["old code that passes closes an expectation", "lib/triage.mjs", "  if (f.class === \"expectation changed\") return person(", "  if (fact?.says === \"no news\") return closed(\"x\");\n  if (f.class === \"expectation changed\") return person("],
  ["one input is enough", "lib/triage.mjs", "fact.inputs >= ENOUGH", "fact.inputs >= 1"],
  ["a function that differs is an agent's", "lib/triage.mjs", "if (fact?.says === \"differs\") return person(`we now differ: on", "if (false) return person(`we now differ: on"],
  ["a route is an inner piece", "lib/triage.mjs", "return person(\"a new capability near ours\");", "{}"],
  ["every new function is an inner piece", "lib/triage.mjs", "if (usedBy && !usedBy.has(key(f))) return closed(", "if (true) return closed("],
  ["a test that names it counts", "lib/triage.mjs", "&& isCode(c.path) && !isTest(c.path)", "&& isCode(c.path)"],
  ["an agent closes what is the person's", "lib/triage.mjs", "if (said.reader !== \"agent\") return said;", "if (said.reader === \"closed\") return said;"],
  ["an agent closes with no reason", "lib/triage.mjs", " && d.why?.trim())\n    .sort", ")\n    .sort"],
  ["an agent's proposal to take is closed", "lib/triage.mjs", "const CLOSES = new Set([\"no-effect\", \"later\"])", "const CLOSES = new Set([\"no-effect\", \"later\", \"take\"])"],
  ["what was closed stays closed", "lib/triage.mjs", "const again = said.reader", "const again = false && said.reader"],
  ["a line opens everything", "lib/triage.mjs", "d.reopen && d.path === f.path && (!d.name || d.name === f.name)", "d.reopen && d.path === f.path"],
  ["a refused thing is a line for each file", "lib/triage.mjs", "? \"refused\" :", "? `refused ${f.path}` :"],
  ["an inner piece nobody reads is closed", "lib/triage.mjs", "f.why === INNER && !read_.has(f.path)", "false"],
  ["a refused line has no reasons", "lib/triage.mjs", "g.reasons.size ?", "false ?"],
  ["closings are not dispositions", "lib/triage.mjs", "disposition: f.as, why: f.why", "disposition: \"closed\", why: f.why"],
  ["what was decided is asked again", "lib/triage.mjs", "if (told) return", "if (false) return"],
  ["the report has no readers", "lib/report.mjs", "if (triaged) out.push", "if (false) out.push"],
  ["any answer is the same", "judge/compare.mjs", "JSON.stringify(theirs) === JSON.stringify(ours) ?", "true ?"],
  ["a list has no order", "judge/compare.mjs", "Array.isArray(x) ? x.map(stable)", "Array.isArray(x) ? x.map(stable).sort()"],
  ["what we know of a difference hides every one", "judge/compare.mjs", "sha(r.args)} ${sha(r.theirs)}`", "sha(r.args)}`"],
  ["a throw nobody expects is an answer", "judge/compare.mjs", "if (c.threw && p.length < 2)", "if (false)"],
  ["a case answered in part is the same", "judge/facts.mjs", "calls.every((k) => named.has(k)) && ", "true && "],
  ["a difference is lost among the same", "judge/facts.mjs", "if (differ.length) out", "if (differ.length === of.length) out"],
  ["what differed already is the same, of a case", "judge/facts.mjs", "of.every((a) => a.says === \"same\")", "of.every((a) => a.says === \"same\" || a.says === \"differed already\")"],
  ["what differed already is the same, of a function", "judge/facts.mjs", "f.already ? \"differed already\" : ", ""],
  ["the same input is counted again", "judge/facts.mjs", "{ same: new Set(), differ: new Set(), already: 0 }", "{ same: { size: 0, add() { this.size += 1; } }, differ: new Set(), already: 0 }"],
  ["a case that failed is no news", "judge/facts.mjs", "mine.every((r) => r.ok)", "mine.length"],
  ["a name that is not there is skipped in silence", "judge/record.mjs", "{ console.log(\"NOT A FUNCTION THERE\", file + \"#\" + f); continue; }", "continue;"],
  ["a module is wrapped again", "judge/record.mjs", "if (t.includes(\"const __r=(fn\")) continue;", ""],
];

const only = process.argv[2];

function bite([name, file, from, to]) {
  const copy = mkdtempSync(join(tmpdir(), "upstream-bite-"));
  const clean = () => rmSync(copy, { recursive: true, force: true });
  for (const dir of ["lib", "test", "judge"]) cpSync(join(here, dir), join(copy, dir), { recursive: true });
  cpSync(join(here, "package.json"), join(copy, "package.json"));
  symlinkSync(join(here, "node_modules"), join(copy, "node_modules"));
  const text = readFileSync(join(copy, file), "utf8");
  if (!text.includes(from)) { clean(); return Promise.resolve([false, `${name}: the fault does not apply any more`]); }
  writeFileSync(join(copy, file), text.replace(from, () => to));
  return new Promise((done) => {
    // A fault of the judge or of the triage has its own tests; the rest of the suite says nothing of it.
    const tests = file.startsWith("judge/") ? "test/judge-run.test.mjs" : file === "lib/triage.mjs" ? "test/triage.test.mjs" : "test/*.test.mjs";
    const run = spawn("sh", ["-c", `"${process.execPath}" --test ${tests}`], { cwd: copy });
    let said = "";
    run.stdout.on("data", (d) => { said += d; });
    run.on("close", (status) => {
      clean();
      const failed = Number(/(?:#|ℹ) fail (\d+)/.exec(said)?.[1] ?? -1);
      done(status !== 0 && failed !== 0 ? [true, `${name}: ${failed} red`] : [false, `${name}: nothing went red`]);
    });
  });
}

const queue = FAULTS.filter((f) => !only || f[0].includes(only) || f[1].startsWith(only));
let bit = 0, blunt = 0;
const worker = async () => {
  for (let f = queue.shift(); f; f = queue.shift()) {
    const [caught, line] = await bite(f);
    if (caught) bit += 1; else blunt += 1;
    console.log(`${caught ? "✓" : "✗"} ${line}`);
  }
};
await Promise.all([worker(), worker(), worker()]);
console.log(`${bit} caught, ${blunt} not`);
process.exitCode = blunt ? 1 : 0;
