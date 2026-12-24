import { randomBytes } from "node:crypto";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { once } from "node:events";
import { PingVela, httpTransport } from "@pingvela/sdk";
import tricore from "../tricore/index.cjs";
import { createGateway } from "./index.mjs";

const dir = mkdtempSync(join(tmpdir(), "pingvela-"));
const core = new tricore.TriCore(tricore.openStore("demo", false, dir));
const token = randomBytes(32).toString("hex");
const server = createGateway(core, { token });
try {
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  const baseUrl = "http://127.0.0.1:" + server.address().port;
  const client = new PingVela(httpTransport({ baseUrl, token }));
  for (const chat of await client.chats({ unread: true })) {
    const [last] = await client.messages(chat.key, { take: 1 });
    console.log(chat.source, chat.title, "→", last.body);
  }
} finally {
  await new Promise(resolve => server.close(resolve));
  await core.close();
  rmSync(dir, { recursive: true, force: true });
}
