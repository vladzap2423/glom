import { once } from "node:events";
import { readFile } from "node:fs/promises";
import { openRuntime } from "../runtime/index.mjs";
import { createAccountGateway } from "./accounts.mjs";
import { createMcpGateway } from "../mcp/index.mjs";

const { GLOM_HOME: dir, GLOM_MASTER_KEY: secret, GLOM_TOKEN: token,
  GLOM_MCP_TOKEN: agent, GLOM_GRANTS: file, GLOM_PYTHON: pythonPath } = process.env;
if (!dir || !/^[a-f0-9]{64}$/i.test(secret ?? "") || !token)
  throw Error("Set GLOM_HOME, GLOM_MASTER_KEY (32 bytes in hex), GLOM_TOKEN");
if (agent && (!file || agent === token) || token === secret || agent === secret)
  throw Error("Use separate secrets and configure GLOM_GRANTS for MCP");

const runtime = await openRuntime({ dir, masterKey: Buffer.from(secret, "hex"), pythonPath, allowQueuedSend: process.env.GLOM_WRITE === "1" });
const servers = [];
async function listen(server, port) {
  servers.push(server);
  const host = process.env.GLOM_CONTAINER === "1" ? "0.0.0.0" : "127.0.0.1";
  server.listen(Number(port), host);
  await once(server, "listening");
  server.on("error", () => process.emit("SIGTERM"));
  console.log("Glom " + (servers.length === 1 ? "API" : "MCP") + " on " + host + ":" + server.address().port);
}
try {
  await listen(createAccountGateway(runtime, { token, allowSend: process.env.GLOM_WRITE === "1" }),
    process.env.PORT ?? 8787);
  if (agent) {
    const grants = async () => JSON.parse(await readFile(file, "utf8"));
    await grants();
    await listen(createMcpGateway(runtime, { token: agent, grants, allowStats: process.env.GLOM_MCP_STATS === "1",
      allowSend: process.env.GLOM_MCP_WRITE === "1" }), process.env.GLOM_MCP_PORT ?? 8788);
  }
  await new Promise(resolve => {
    process.once("SIGINT", resolve);
    process.once("SIGTERM", resolve);
  });
} finally {
  await Promise.all(servers.map(server => new Promise(resolve => server.close(resolve))));
  await runtime.close();
}
