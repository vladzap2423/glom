import { once } from "node:events";
import { execFile } from "node:child_process";
import { promisify } from "node:util";
import { randomBytes } from "node:crypto";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { mkdtempSync, rmSync } from "node:fs";
import { openRuntime } from "../runtime/index.mjs";
import { createAccountGateway } from "../gateway/accounts.mjs";
import { GlomAccounts, httpTransport } from "@glom/sdk";
import assert from "node:assert/strict";
import prebuilt from "prebuilt-tdlib";

const dir = mkdtempSync(join(tmpdir(), "glom-interop-"));
const runtime = await openRuntime({ dir, masterKey: randomBytes(32) });
const token = randomBytes(32).toString("hex");
const server = createAccountGateway(runtime, { token });
try {
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  const baseUrl = "http://127.0.0.1:" + server.address().port;
  const client = new GlomAccounts(httpTransport({ baseUrl, token }));
  const { id } = await client.create("Telegram");
  const api = client.account(id);
  assert.equal((await api.auth()).step, "keys");
  const store = runtime.get(id).store;
  const key = store.chat("Telegram", "123", "456", "Коллеги", 1);
  store.msg(key, "9", 1700000000000, "Анна", "Привет 🌿");
  assert.equal((await api.messages(key))[0].body, "Привет 🌿");
  const env = { ...process.env, PV_TEST_URL: baseUrl, PV_TEST_TOKEN: token,
    GLOM_TDLIB_PATH: prebuilt.getTdjson() };
  const platforms = process.argv.slice(2);
  if (!platforms.length) throw Error("Specify android, apple and/or windows");
  for (const platform of platforms) {
    const [command, ...args] = {
      android: process.platform === "win32" ? ["pwsh.exe", "-NoProfile", "-File", "android/build.ps1", "-Test"] : ["sh", "android/build.sh", "test"],
      apple: ["swift", "test", "--package-path", "apple"],
      windows: ["dotnet", "run", "--project", "windows/Glom.Tests"],
    }[platform];
    const { stdout } = await promisify(execFile)(command, args, { env });
    assert.match(stdout, /GLOM_INTEROP_OK/);
    console.log(platform + " ↔ Glom HTTP OK");
  }
} finally {
  await new Promise(resolve => server.close(resolve));
  await runtime.close();
  rmSync(dir, { recursive: true, force: true });
}
