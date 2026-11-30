// The register, read and indexed for the watch.
import { readFileSync } from "node:fs";

export const MASK = "•••";
export const TAKEN = new Set(["same", "adapted", "wrong-for-one"]);
export const BUILT = new Set(["delivered", "engine-only"]);

export function readRegister(path) {
  const rows = readFileSync(path, "utf8").split("\n").filter(Boolean).map((l) => JSON.parse(l));
  return { head: rows[0], lines: rows.slice(1) };
}

// A name the register may not hold is written with three dots: here it is the one name
// of the list that fits, and no other will do.
export function unmask(name, names) {
  if (!name.includes(MASK)) return name;
  const wanted = new RegExp(`^${name.split(MASK).map((p) => p.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")).join("[A-Za-z0-9]+")}$`);
  const fits = [...new Set(names)].filter((n) => wanted.test(n));
  return fits.length === 1 ? fits[0] : null;
}

// What a row is to us decides what a change to it is called.
export function standing(line) {
  if (line.how === "not-taken") return "refused";
  return BUILT.has(line.state) || (line.ours.length && line.state !== "to do") ? "taken" : "later";
}

// The strongest of several: a thing one row took and another refused was taken.
export function strongest(standings) {
  return ["taken", "later", "refused"].find((s) => standings.includes(s)) ?? "refused";
}
