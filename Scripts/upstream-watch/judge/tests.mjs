// tests.mjs <modules.json> <judged.json>…: the test files of the pure cases that call one of the modules. A file most of whose cases
// open a database is left out: to run it takes minutes and its calls are no case's of ours.
import fs from "node:fs";
const [, , modules, ...lists] = process.argv, known = new Set(Object.keys(JSON.parse(fs.readFileSync(modules, "utf8"))));
const cases = lists.flatMap((l) => JSON.parse(fs.readFileSync(l, "utf8"))), count = new Map();
for (const c of cases) {
  const n = count.get(c.path) ?? { pure: 0, db: 0, calls: false };
  count.set(c.path, { pure: n.pure + (c.can !== "no" ? 1 : 0), db: n.db + (c.can === "no" && /database/.test(c.why ?? "") ? 1 : 0), calls: n.calls || (c.can !== "no" && (c.calls ?? []).some((k) => known.has(k.split("#")[0]))) });
}
for (const [f, n] of [...count].sort()) if (n.calls && n.pure > n.db) process.stdout.write(f + "\n");
