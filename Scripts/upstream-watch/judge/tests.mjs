// tests.mjs <modules.json>: the test files of /app that import one of the modules, by the module's name, and open no database
import fs from "node:fs"; import { execSync } from "node:child_process";
const mods = Object.keys(JSON.parse(fs.readFileSync(process.argv[2], "utf8"))).map((m) => m.split("/").pop().replace(/\.tsx?$/, ""));
const files = execSync("cd /app && find packages server ui cli -path '*/node_modules' -prune -o \\( -name '*.test.ts' -o -name '*.test.tsx' \\) -print", { encoding: "utf8", maxBuffer: 1e8 }).trim().split("\n");
for (const f of files) {
  const t = fs.readFileSync("/app/" + f, "utf8");
  if (/embedded-postgres|startEmbedded|createTestDb|getEmbeddedPostgres|@vitest-environment jsdom/.test(t)) continue;
  if (mods.some((m) => new RegExp(`from\\s+["'][^"']*(^|/)${m.replace(/[-.]/g, "\\$&")}(\\.js|\\.ts)?["']`).test(t))) console.log(f);
}
