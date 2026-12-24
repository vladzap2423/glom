import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { once } from "node:events";
import tricore from "../tricore/index.cjs";
import { createGateway } from "./index.mjs";

const { PINGVELA_TOKEN: token, PINGVELA_DIR: profile, PORT = "8787" } = process.env;
if (!token) throw Error("Set PINGVELA_TOKEN");
const dir = profile || mkdtempSync(join(tmpdir(), "pingvela-"));
const store = tricore.openStore(profile ? "live" : "demo", !!profile, dir);
const core = new tricore.TriCore(store, { readOnly: true });
try {
  const server = createGateway(core, { token });
  server.listen(Number(PORT), "127.0.0.1");
  await once(server, "listening");
  console.log("PingVela", store.mode, "read-only http://127.0.0.1:" + server.address().port);
  const stop = () => server.close();
  process.once("SIGINT", stop);
  process.once("SIGTERM", stop);
  await once(server, "close");
} finally {
  await core.close();
  if (!profile) rmSync(dir, { recursive: true, force: true });
}
