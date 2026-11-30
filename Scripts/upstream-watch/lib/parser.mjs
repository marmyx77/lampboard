// The TypeScript parser the watch reads with, pinned.
//
// It comes from npm, one package, by `npm ci` in this folder (package-lock.json
// carries its sha512), and from nowhere else: the hashes in the register are made of
// its syntax tree, so another version would call everything changed. The file that
// is loaded is checked against the digest below before it runs. UPSTREAM_TYPESCRIPT
// may name another copy of the same file, for a machine without the network; it has
// to be the same bytes.
import { createHash } from "node:crypto";
import { existsSync, readFileSync } from "node:fs";
import { createRequire } from "node:module";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

export const VERSION = "5.9.3";
export const SHA256 = "3ae902c92cc44dace175c0e69e13a4b0899f6983c6121d76b9ab8dd5795e7675";

const here = dirname(fileURLToPath(import.meta.url));

export function parserPath(env = process.env) {
  if (env.UPSTREAM_TYPESCRIPT) return env.UPSTREAM_TYPESCRIPT;
  return join(here, "..", "node_modules", "typescript", "lib", "typescript.js");
}

export function loadParser(env = process.env) {
  const path = parserPath(env);
  if (!existsSync(path)) {
    throw new Error(`no parser: run npm ci --ignore-scripts in Scripts/upstream-watch (looked for ${path})`);
  }
  const found = createHash("sha256").update(readFileSync(path)).digest("hex");
  if (found !== SHA256) throw new Error(`the parser is not typescript ${VERSION}: sha256 ${found.slice(0, 12)}`);
  return createRequire(import.meta.url)(path);
}
