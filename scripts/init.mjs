import { mkdirSync, writeFileSync, existsSync } from "node:fs";
import { randomBytes } from "node:crypto";
import { join } from "node:path";

// Run from the repository root. Never replace keys for an existing profile.
const secret = () => randomBytes(32).toString("hex");
const config = ".env.glom";
const rules = join("deploy", "policy", "grants.json");
if (existsSync(config) || existsSync(".env.pingvela") || existsSync("data/registry.sqlite"))
  throw Error("Configuration or profile already exists. Restore the original key instead of replacing it.");
mkdirSync(join("deploy", "policy"), { recursive: true, mode: 0o711 });
if (!existsSync(rules)) writeFileSync(rules, "[]\n", { flag: "wx", mode: 0o644 });
writeFileSync(config, [
  "GLOM_HOME=./data",
  "GLOM_MASTER_KEY=" + secret(),
  "GLOM_TOKEN=" + secret(),
  "GLOM_MCP_TOKEN=" + secret(),
  "GLOM_GRANTS=./deploy/policy/grants.json",
  "GLOM_WRITE=0",
  "GLOM_MCP_WRITE=0",
  "",
].join("\n"), { flag: "wx", mode: 0o600 });
console.log("Created .env.glom. Back it up privately. No secrets were printed.");
