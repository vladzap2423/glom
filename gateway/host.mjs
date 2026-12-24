import { once } from "node:events";
import { readFile } from "node:fs/promises";
import { openRuntime } from "../runtime/index.mjs";
import { createAccountGateway } from "./accounts.mjs";
import { createMcpGateway } from "../mcp/index.mjs";

const { PINGVELA_HOME: dir, PINGVELA_MASTER_KEY: secret, PINGVELA_TOKEN: token,
  PINGVELA_MCP_TOKEN: agent, PINGVELA_GRANTS: file, PINGVELA_PYTHON: pythonPath } = process.env;
if (!dir || !/^[a-f0-9]{64}$/i.test(secret ?? "") || !token)
  throw Error("Set PINGVELA_HOME, PINGVELA_MASTER_KEY (32 bytes in hex), PINGVELA_TOKEN");
if (agent && (!file || agent === token) || token === secret || agent === secret)
  throw Error("Use separate secrets and configure PINGVELA_GRANTS for MCP");

const runtime = await openRuntime({ dir, masterKey: Buffer.from(secret, "hex"), pythonPath, allowQueuedSend: process.env.PINGVELA_WRITE === "1" });
const servers = [];
async function listen(server, port) {
  servers.push(server);
  const host = process.env.PINGVELA_CONTAINER === "1" ? "0.0.0.0" : "127.0.0.1";
  server.listen(Number(port), host);
  await once(server, "listening");
  server.on("error", () => process.emit("SIGTERM"));
  console.log("PingVela " + (servers.length === 1 ? "API" : "MCP") + " on " + host + ":" + server.address().port);
}
try {
  await listen(createAccountGateway(runtime, { token, allowSend: process.env.PINGVELA_WRITE === "1" }),
    process.env.PORT ?? 8787);
  if (agent) {
    const grants = async () => JSON.parse(await readFile(file, "utf8"));
    await grants();
    await listen(createMcpGateway(runtime, { token: agent, grants, allowStats: process.env.PINGVELA_MCP_STATS === "1",
      allowSend: process.env.PINGVELA_MCP_WRITE === "1" }), process.env.PINGVELA_MCP_PORT ?? 8788);
  }
  await new Promise(resolve => {
    process.once("SIGINT", resolve);
    process.once("SIGTERM", resolve);
  });
} finally {
  await Promise.all(servers.map(server => new Promise(resolve => server.close(resolve))));
  await runtime.close();
}
