import { once } from "node:events";
import { createInterface } from "node:readline";
import { createAccountGateway, openRuntime } from "@pingvela/runtime";

const lines = createInterface({input: process.stdin});
const [config] = await once(lines, "line");
const {dir, key, token} = JSON.parse(config);
if (!dir || !/^[0-9a-f]{64}$/i.test(key) || !/^[0-9a-f]{64}$/i.test(token) || token === key)
  throw Error("Invalid configuration");
const stopped = new Promise(resolve => {
  lines.once("close", resolve);
  if (process.stdin.readableEnded) resolve();
});
const runtime = await openRuntime({dir, masterKey:Buffer.from(key,"hex"), pythonPath:process.env.PINGVELA_PYTHON});
const server = createAccountGateway(runtime, {token, allowSend:false});
try {
  server.listen(0, "127.0.0.1");
  await once(server,"listening");
  console.log(server.address().port);
  await stopped;
} finally {
  await new Promise(resolve => server.close(resolve));
  await runtime.close();
}
