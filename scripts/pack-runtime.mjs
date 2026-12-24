// Stage only known library files. Never package profiles, logs, caches or .env files.
import { readFileSync, mkdirSync, mkdtempSync, writeFileSync, rmSync, copyFileSync, readdirSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, dirname, resolve } from "node:path";
import { execFileSync } from "node:child_process";
const json = file => JSON.parse(readFileSync(file, "utf8"));
const { version, dependencies, engines } = json("package.json");
const lock = json("package-lock.json").packages;
const stage = mkdtempSync(join(tmpdir(), "pingvela-package-"));
const output = resolve("releases");
mkdirSync(output, { recursive: true });
function copy(file) {
  mkdirSync(join(stage, dirname(file)), { recursive: true });
  copyFileSync(file, join(stage, file));
}
try {
  for (const dir of ["runtime", "gateway", "mcp", "tricore", "tricore/adapters", "sdk/dist"]) {
    for (const file of readdirSync(dir)) {
      if (!/\.(?:[mc]?js|d\.ts|py)$/.test(file) || file.includes(".test.") || /^(?:demo|example|serve)\./.test(file) || (dir === "gateway" && file === "host.mjs") || (dir === "mcp" && file === "watch.mjs")) continue;
      copy(join(dir, file));
    }
  }
  for (const file of ["vendor/README.md", "vendor/sha256.json", "vendor/verify.cjs", "max-platforms.lock"]) copy(file);
  for (const file of Object.keys(json("vendor/sha256.json"))) copy("vendor/" + file);
  for (const doc of ["BACKUP.md","ENCRYPTION.md"]) copyFileSync("runtime/"+doc,join(stage,doc));
  copyFileSync("runtime/README.md", join(stage, "README.md"));
  for (const file of ["gateway/proposals.mjs", "gateway/changes.mjs", "gateway/index.mjs", "gateway/accounts.mjs", "gateway/files.mjs", "mcp/index.mjs"]) {
    const path = join(stage, file);
    writeFileSync(path, readFileSync(path, "utf8").replace('"@pingvela/sdk"', '"../sdk/dist/index.js"'));
  }
  for (const name of Object.keys(dependencies)) dependencies[name] = lock["node_modules/" + name].version;
  writeFileSync(join(stage, "package.json"), JSON.stringify({
    name: "@pingvela/runtime", version, type: "module", engines, dependencies,
    main: "./runtime/library.mjs", types: "./runtime/library.d.ts",
    exports: { ".": { types: "./runtime/library.d.ts", default: "./runtime/library.mjs" } },
  }, null, 2));
  execFileSync(process.execPath, [process.env.npm_execpath, "pack", "--silent", "--pack-destination", output],
    { cwd: stage, stdio: "inherit" });
} finally {
  rmSync(stage, { recursive: true, force: true });
}
