// What a person, or the agent that proposes, reads: the findings in groups, what was
// done about each, and what was not looked at.
import { disposition } from "./advance.mjs";
import { QUIET } from "./compare.mjs";

const ORDER = ["cannot be read", "expectation changed", "code changed", "gone", "new case", "new near", "later changed", "refused changed", "type changed", "set up otherwise", "moved only"];
const MEANING = {
  "expectation changed": "a case we took expects something else now",
  "code changed": "what we took was changed (a fix, or a new rule)",
  "gone": "what we follow is not there any more",
  "new case": "a new case beside cases we took or left for later",
  "new near": "something new beside what we took",
  "later changed": "what we left for later has changed",
  "refused changed": "what we refused has changed: the refusal may stop being right",
  "type changed": "only a type: nothing that is done has changed",
  "set up otherwise": "a case that expects the same, called or set up in another way",
  "moved only": "moved or renamed, nothing to decide",
  "cannot be read": "the parser of this tool cannot read it: nothing can be said",
};

export function groups(findings) {
  const map = new Map();
  for (const f of findings) {
    const key = `${f.class}\t${f.path}`;
    if (!map.has(key)) map.set(key, { class: f.class, path: f.path, names: [], rows: new Set(), commits: new Set() });
    const g = map.get(key);
    g.names.push(f.name + (f.via ? ` (through ${f.via})` : "") + (f.to ? ` → ${f.to}` : "") + (f.table ? ` [${f.table.slice(0, 6).join("; ")}]` : ""));
    (f.rows.length ? f.rows : f.folder ?? []).forEach((r) => g.rows.add(r));
    (f.commits ?? []).forEach((c) => g.commits.add(c));
  }
  return [...map.values()].sort((a, b) => ORDER.indexOf(a.class) - ORDER.indexOf(b.class) || (a.path < b.path ? -1 : 1));
}

export function reportText(result, register, dispositions = []) {
  const list = groups(result.findings);
  const out = [`# Upstream, ${result.from.slice(0, 8)} to ${result.to.slice(0, 8)} (${result.at.slice(0, 10)})`, "",
    `${result.commits} commits. Followed: ${result.followed.hooks} declarations and ${result.followed.cases} cases of ${register.lines.length} behaviours. ` +
    `${result.findings.length} findings in ${list.length} groups.`, ""];
  const open = result.findings.filter((f) => !QUIET.has(f.class) && !disposition(dispositions, f)).length;
  out.push(`Open: ${open}.`, "");
  for (const cls of ORDER) {
    const of = list.filter((g) => g.class === cls);
    if (!of.length) continue;
    out.push(`## ${cls} (${of.reduce((n, g) => n + g.names.length, 0)}): ${MEANING[cls]}`, "");
    for (const g of of) {
      const decided = [...new Set(result.findings.filter((f) => f.class === cls && f.path === g.path).map((f) => disposition(dispositions, f)).filter(Boolean).map((d) => `**${d.disposition}**: ${d.why}`))];
      out.push(`- \`${g.path}\`: ${g.names.slice(0, 12).join("; ")}${g.names.length > 12 ? `; and ${g.names.length - 12} more` : ""}`,
        `  rows ${[...g.rows].sort().slice(0, 14).join(" ") || "none"}; ${[...g.commits].slice(0, 4).join(" | ") || "commits not looked at"}`);
      for (const d of decided) out.push(`  ${d}`);
    }
    out.push("");
  }
  if (result.notes.length) out.push("## Release notes to read", "", ...result.notes.map((n) => `- ${n}`), "");
  if (result.setup.length) out.push("## Helpers of cases we took that changed", "", ...result.setup.map((s) => `- ${s.path}: ${s.rows.slice(0, 10).join(" ")}`), "");
  if (result.beside?.functions.length || result.beside?.files.length) {
    out.push("## Changed beside, hooked by nobody (read, or not: no disposition is asked)", "");
    for (const b of result.beside.functions) out.push(`- ${b.path}: ${b.names.slice(0, 10).join("; ")}${b.names.length > 10 ? `; and ${b.names.length - 10} more` : ""} (rows ${b.rows.slice(0, 8).join(" ")})`);
    if (result.beside.files.length) out.push(`- new files: ${result.beside.files.slice(0, 40).join("; ")}${result.beside.files.length > 40 ? `; and ${result.beside.files.length - 40} more` : ""}`);
    out.push("");
  }
  out.push("## Not seen", "",
    `- ${result.blind.casesWithATitleMadeAtRunTime} cases have a title made at run time, ${result.blind.casesInALoop} are made in a loop: the table is compared, a single row of it is not told apart.`,
    `- ${result.blind.notAtThisCommit} things the register names are not at the first commit.`,
    "- What a declaration calls in another file, unless that is hooked too; what is made of strings, snapshots, fixtures on disk, SQL and migrations.", "");
  return out.join("\n");
}
