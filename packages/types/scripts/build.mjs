// The package is types-only: every src file contains declarations, so the
// declaration output is the source itself. This emits dist/*.d.ts from
// src/*.ts plus empty runtime entry points (import/require a no-op).
import { cpSync, mkdirSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const src = join(root, "src");
const dist = join(root, "dist");

rmSync(dist, { recursive: true, force: true });
mkdirSync(dist, { recursive: true });

for (const file of readdirSync(src)) {
  if (!file.endsWith(".ts")) continue;
  cpSync(join(src, file), join(dist, file.replace(/\.ts$/, ".d.ts")));
}

writeFileSync(join(dist, "index.js"), "export {};\n");
writeFileSync(join(dist, "index.cjs"), "module.exports = {};\n");

console.log(`built ${readdirSync(dist).length} files in dist/`);
