// facts.mjs <out.json> --judged <judged.json> --answers <out of compare.mjs> [--follow <follow.json> --old <out dir of theirs-old.sh>]
// What the runs say, by case and by function, as `watch.mjs triage` reads it. A case is the same only when every function it calls
// was called, has an adapter and was answered alike; one answer of another kind makes it differ; anything less says nothing, and
// neither does what differed already when we took it.
import fs from "node:fs";

const placeholder = /%[sdifjo#]|\$\{[^}]*\}|\$[A-Za-z_][\w.]*/;
const escape = (t) => t.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
export const fits = (title) => (placeholder.test(title) ? ((re) => (t) => re.test(t))(new RegExp(`^${title.split(new RegExp(placeholder, "g")).map(escape).join("[\\s\\S]*")}$`)) : (t) => t === title);

export function caseFacts(judged, answers) {
  const byFile = new Map();
  for (const a of answers) if (a.test) byFile.set(a.file, [...(byFile.get(a.file) ?? []), { ...a, title: a.test.replaceAll(" > ", " › ") }]);
  const out = {};
  for (const c of judged) {
    if (c.can === "no") continue;
    const calls = (c.calls ?? []).filter((k) => /#[a-z]/.test(k)), is = fits(c.title);
    const of = (byFile.get(c.path) ?? []).filter((a) => is(a.title));
    const differ = of.filter((a) => a.says === "differs");
    const named = new Set(of.map((a) => a.fn));
    const whole = calls.length && calls.every((k) => named.has(k)) && of.every((a) => a.says === "same");
    if (differ.length) out[`${c.path} › ${c.title}`] = { says: "differs", calls: of.length, how: `${differ[0].fn.split("#")[1]} answers ${short(differ[0].ours)}, theirs ${short(differ[0].theirs)}` };
    else if (whole) out[`${c.path} › ${c.title}`] = { says: "same", calls: of.length };
  }
  return out;
}

const short = (x) => JSON.stringify(x).slice(0, 60);

export function functionFacts(answers) {
  const by = new Map();
  for (const a of answers) {
    const f = by.get(a.fn) ?? by.set(a.fn, { same: new Set(), differ: new Set(), already: 0 }).get(a.fn);
    if (a.says === "same") f.same.add(JSON.stringify(a.args));
    if (a.says === "differed already") f.already += 1;
    if (a.says === "differs") f.differ.add(JSON.stringify(a.args));
  }
  return Object.fromEntries([...by].filter(([, f]) => f.same.size || f.differ.size).map(([fn, f]) =>
    [fn, { says: f.differ.size ? "differs" : f.already ? "differed already" : "same", inputs: f.same.size + f.differ.size, differ: f.differ.size }]));
}

// Their new and changed cases on their own old code: one that passes there is no news.
export function oldFacts(dir, findings) {
  const files = fs.readFileSync(`${dir}/files.txt`, "utf8").split("\n").filter(Boolean), out = {};
  const of = new Map(findings.filter((f) => f.kind === "case").map((f) => [f.path, []]));
  for (const f of findings) if (f.kind === "case" && f.class !== "gone") of.get(f.path).push(f);
  files.forEach((file, i) => {
    let run;
    try { run = JSON.parse(fs.readFileSync(`${dir}/r${i + 1}.json`, "utf8")); } catch { return; }
    const ran = run.testResults.flatMap((t) => t.assertionResults).map((a) => ({ title: [...a.ancestorTitles, a.title].join(" › "), ok: a.status === "passed" }));
    for (const f of of.get(file) ?? []) {
      const is = fits(f.name), mine = ran.filter((r) => is(r.title));
      if (mine.length && mine.every((r) => r.ok)) out[`${file} › ${f.name}`] = { says: "no news" };
    }
  });
  return out;
}

if (process.argv[1]?.endsWith("facts.mjs")) {
  const [, , out, ...rest] = process.argv, arg = (n) => { const i = rest.indexOf(`--${n}`); return i < 0 ? null : rest[i + 1]; };
  const read = (f) => JSON.parse(fs.readFileSync(f, "utf8"));
  const answers = read(arg("answers")), follow = arg("follow") && read(arg("follow"));
  const old = arg("old") && follow ? oldFacts(arg("old"), follow.findings) : {};
  const facts = { cases: { ...old, ...caseFacts(read(arg("judged")), answers) }, functions: functionFacts(answers) };
  fs.writeFileSync(out, JSON.stringify(facts));
  const count = (o) => Object.values(o).reduce((n, f) => ({ ...n, [f.says]: (n[f.says] ?? 0) + 1 }), {});
  console.log("cases", JSON.stringify(count(facts.cases)), "functions", JSON.stringify(count(facts.functions)));
}
