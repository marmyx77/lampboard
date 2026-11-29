// Who reads a finding: nobody, when a fact closes it; an agent, that proposes; or the
// person, for four things only: we now differ, an expectation changed, a refused thing
// changed, a new capability near ours. What a fact or an agent closes keeps its reason, is
// listed, and one line opens it again ({"path", "name", "reopen": true} in the
// dispositions). An agent's "take", "not-for-us" and "capability" go to the person.
import { QUIET } from "./compare.mjs";
import { disposition } from "./advance.mjs";
import { BUILT } from "./register.mjs";
import { isCode, isTest } from "./snapshot.mjs";

// So many distinct inputs of a function, answered alike, before a change to it is closed.
export const ENOUGH = 5;

// What an agent may close by its own word, and what it only raises.
const CLOSES = new Set(["no-effect", "later"]), RAISES = new Set(["take", "not-for-us", "capability"]);

export const emptyFacts = () => ({ cases: {}, functions: {} });

export function triage(result, { facts = emptyFacts(), usedBy = null, dispositions = [], proposals = [], register = null } = {}) {
  const ours = { cases: casesOf(register), refused: new Set((register?.lines ?? []).filter((l) => l.how === "not-taken").map((l) => l.id)), built: new Set((register?.lines ?? []).filter((l) => BUILT.has(l.state)).map((l) => l.id)) };
  const list = result.findings.filter((f) => !QUIET.has(f.class)).map((f) => {
    const told = disposition(dispositions, f);
    if (told) return { ...f, reader: "decided", why: `${told.disposition}: ${told.why}` };
    const said = proposed(read(f, facts, usedBy, ours), f, proposals);
    const again = said.reader === "closed" && dispositions.some((d) => d.reopen && d.path === f.path && (!d.name || d.name === f.name));
    return { ...f, ...(again ? { reader: "agent", why: `opened again by hand (it was closed: ${said.why})` } : said) };
  });
  // An inner piece is read with what changed in its file: where nothing else is, it is read.
  const read_ = new Set(list.filter((f) => f.reader === "agent" || f.reader === "person").map((f) => f.path));
  return list.map((f) => (f.why === INNER && !read_.has(f.path) ? { ...f, reader: "agent", why: "a new inner piece, and nothing else of its file is read" } : f));
}

const INNER = "an inner piece: nothing outside its file names it, and what changed in its file is read";

const closed = (why, as = "no-effect") => ({ reader: "closed", why, as });
const agent = (why) => ({ reader: "agent", why });
const person = (why) => ({ reader: "person", why });

// An agent's word is heard only on what is the agent's to read, and with its reason.
function proposed(said, f, proposals) {
  if (said.reader !== "agent") return said;
  const p = proposals.filter((d) => d.path === f.path && (!d.class || d.class === f.class) && (!d.name || d.name === f.name) && d.why?.trim())
    .sort((a, b) => Number(Boolean(b.name)) - Number(Boolean(a.name)))[0];
  if (p && CLOSES.has(p.proposal)) return { reader: "closed", why: p.why, as: p.proposal, by: "an agent" };
  return p && RAISES.has(p.proposal) ? person(`an agent proposes ${p.proposal}: ${p.why}`) : said;
}

// What each case became for the rows that have it: `path › title` → "same", "later"…
function casesOf(register) {
  const map = new Map();
  for (const line of register?.lines ?? []) for (const g of line.cases) for (const c of g.of) {
    const k = `${g.file} › ${c.title}`;
    map.set(k, [...(map.get(k) ?? []), c.became]);
  }
  return map;
}

function read(f, facts, usedBy, ours) {
  if (f.class === "cannot be read") return person("the tool cannot read it: nothing can be said of it");
  if (f.class === "refused changed" || f.stand === "refused") return readRefused(f, ours);
  if (f.stand === "later") return closed("we have not built it: whoever does reads it as it is then", "later");
  if (f.kind === "case" || f.kind === "file" && f.class === "new case") return readCase(f, facts, ours);
  if (f.class === "code changed") return readFunction(f, facts);
  if (f.class === "new near") return readNew(f, usedBy);
  return agent(f.class === "gone" ? "it is not there any more: where its behaviour went is to be found" : "to be read");
}

// A row nobody took is the person's to think of again. A case left out of a row we took, or
// shall take, is no refusal: it spoke of something that is not here.
function readRefused(f, ours) {
  if (f.rows.some((r) => ours.refused.has(r))) return person("a refused thing changed: what refuses it may not hold any more");
  if (f.isNew && f.rows.some((r) => ours.built.has(r))) return agent("a new case among those we did not take of a row we have");
  return closed("a case we did not take: it speaks of something that is not here");
}

function readCase(f, facts, ours) {
  const key = f.to?.includes(" › ") ? f.to : `${f.to ?? f.path} › ${f.name}`;
  const fact = facts.cases[key];
  if (fact?.says === "differs") return person(`we now differ: ${fact.how ?? "our code answers its input otherwise"}`);
  if (fact?.says === "same") return closed(`our code answers it the same (${fact.calls} calls)`);
  const became = ours.cases.get(`${f.path} › ${f.name}`) ?? [];
  if (!f.isNew && became.length && became.every((b) => b === "not-ported" || b === "later")) {
    return became.includes("later") ? closed("a case we left for later", "later") : closed("a case of something we have not");
  }
  if (f.class === "expectation changed") return person("an expectation changed, and no fact says ours holds it");
  if (fact?.says === "no news") return closed("it passes on their code as it was when we took it");
  return agent(f.class === "gone" ? "a case we took is not there any more" : "a new case beside ours: the same, or something we have not");
}

function readFunction(f, facts) {
  const fact = facts.functions[`${f.path}#${f.name}`] ?? facts.functions[f.to ?? ""];
  if (fact?.says === "differs") return person(`we now differ: on ${fact.differ} of ${fact.inputs} of its recorded inputs`);
  if (fact?.says === "same" && fact.inputs >= ENOUGH) return closed(`as it is now it answers like ours on ${fact.inputs} recorded inputs`);
  return agent("what we took was changed");
}

function readNew(f, usedBy) {
  // A route: something that can be asked for now and could not.
  if (f.kind === "declaration" && /(^|\.)(GET|POST|PUT|PATCH|DELETE|ALL|USE) /.test(f.name)) return person("a new capability near ours");
  if (f.kind === "file") return agent(usedBy && !usedBy.has(key(f)) ? "a new file that nothing names yet" : "a new file near ours: a piece split off, or a new capability");
  if (usedBy && !usedBy.has(key(f))) return closed(INNER);
  return agent("a new function near ours");
}

const key = (f) => `${f.path}#${f.name}`;

// Which of the new things are named by the code of another file. What is new can only be
// named by a file that changed with it; a name met by chance counts, so that a doubt is read.
export function namedElsewhere(mirror, from, to, findings) {
  const fresh = findings.filter((f) => f.class === "new near" && f.stand === "taken");
  const lastOf = (n) => n.split(".").pop(), plain = (n) => /^[A-Za-z_$][\w$]*$/.test(n);
  const words = new Map();
  for (const f of fresh) for (const n of f.name.split(", ").map(lastOf)) if (plain(n)) words.set(n, [...(words.get(n) ?? []), f]);
  const out = new Set(fresh.filter((f) => !f.name.split(", ").map(lastOf).some(plain)).map(key));
  if (!words.size) return out;
  const paths = mirror.changes(from, to).filter((c) => c.status !== "D" && isCode(c.path) && !isTest(c.path)).map((c) => c.path);
  mirror.load(to, paths);
  for (const path of paths) {
    for (const word of new Set(mirror.text(to, path).match(/[A-Za-z_$][\w$]*/g) ?? [])) {
      for (const f of words.get(word) ?? []) if (f.path !== path) out.add(key(f));
    }
  }
  return out;
}

// What is put before somebody: what we refused is one line, with the reasons that may not
// hold any more; anything else is one line for each file.
export function shown(list, reader, register = null) {
  const whyNot = new Map((register?.lines ?? []).filter((l) => l.how === "not-taken").map((l) => [l.id, l.why]));
  const map = new Map();
  for (const f of list.filter((x) => x.reader === reader)) {
    const group = f.class === "refused changed" || f.stand === "refused" ? "refused" : `${f.why.split(":")[0]}\t${f.path}`;
    if (!map.has(group)) map.set(group, { why: f.why, reasons: new Set(), paths: new Set(), names: [], rows: new Set(), commits: new Set() });
    const g = map.get(group);
    g.paths.add(f.path); g.names.push(f.name);
    if (group === "refused") f.rows.forEach((r) => whyNot.has(r) && g.reasons.add(whyNot.get(r)));
    (f.rows.length ? f.rows : f.folder ?? []).forEach((r) => g.rows.add(r));
    (f.commits ?? []).forEach((c) => g.commits.add(c));
  }
  return [...map.values()].map((g) => ({ ...g, why: g.reasons.size ? `${g.why} (${[...g.reasons].sort().join("; ")})` : g.why }));
}

// What facts closed, as dispositions: `advance` reads them like any other.
export const closings = (list) => list.filter((f) => f.reader === "closed")
  .map((f) => ({ path: f.path, class: f.class, name: f.name, disposition: f.as, why: f.why, by: f.by ?? "a fact" }));
