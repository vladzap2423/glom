import test from "node:test";
import assert from "node:assert/strict";
import { once } from "node:events";
import { randomBytes } from "node:crypto";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { PingVela, httpTransport, PingVelaError } from "@pingvela/sdk";
import tricore from "../tricore/index.cjs";
import { createGateway, localTransport } from "./index.mjs";

async function setup(t, allowSend = false) {
  const dir = mkdtempSync(join(tmpdir(), "pingvela-test-"));
  const store = tricore.openStore("live", false, dir, { plaintextFixture: true });
  const core = new tricore.TriCore(store);
  const key = store.chat("Test", "A", "1", "Чат", 2);
  store.msg(key, "a", 10, "Анна", "Привет");
  store.msg(key, "b", 10, "Лев", "Ответ", { reply: "a" });
  store.status("Test", "OK", 10);
  const token = randomBytes(32).toString("hex");
  const server = createGateway(core, { token, allowSend });
  t.after(async () => {
    await new Promise(resolve => server.close(resolve));
    await core.close();
    rmSync(dir, { recursive: true, force: true });
  });
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  const baseUrl = "http://127.0.0.1:" + server.address().port;
  const client = new PingVela(httpTransport({ baseUrl, token }));
  return { client, core, key, baseUrl, token };
}

test("HTTP and local clients agree, including equal-time pagination and quotes", async t => {
  const { core, client, key } = await setup(t);
  const local = new PingVela(localTransport(core));
  assert.deepEqual(await client.chats(), await local.chats());
  assert.equal((await client.chats({ unread: true }))[0].key, key);
  assert.deepEqual(await client.chats({ offset: 1 }), []);
  assert.equal((await client.status())[0].source, "Test");
  const [last] = await client.messages(key, { take: 1 });
  assert.equal(last.quote.body, "Привет");
  const [first] = await client.messages(key, { before: last.cursor });
  assert.equal(first.id, "a");
  assert.equal((await client.search("ПРИВЕТ"))[0].key, key);
  await assert.rejects(client.send({ key, text: "hello" }), { code: "READ_ONLY" });
});

test("only authenticated, bounded, validated requests reach the core", async t => {
  const { client, baseUrl, token, key } = await setup(t);
  const wrong = new PingVela(httpTransport({ baseUrl, token: token + "a" }));
  await assert.rejects(wrong.chats(), { code: "UNAUTHORIZED", status: 401 });
  await assert.rejects(client.chats({ take: 251 }), { code: "INVALID_INPUT" });
  await assert.rejects(client.messages(key, { before: {} }), { code: "INVALID_INPUT" });
  await assert.rejects(client.search(" "), { code: "INVALID_INPUT" });
  await assert.rejects(client.chats({ query: "x".repeat(70000) }), { status: 413 });
  const post = (op, body) => fetch(baseUrl + "/v1/" + op, {
    method: "POST", body,
    headers: { authorization: "Bearer " + token, "content-type": "application/json" },
  });
  for (const op of ["backup", "constructor", "auth", "manage"])
    assert.equal((await post(op, "{}")).status, 404);
  assert.equal((await post("chats", "{")).status, 400);
  assert.equal((await post("chats", '{"__proto__":{}}')).status, 400);
});

test("sending is opt-in, preserves reply ID and never retries on failure", async t => {
  const { client, core, key } = await setup(t, true);
  const calls = [];
  core.register("Test", {
    call() {}, close() {},
    async send(chat, data) {
      calls.push(data);
      if (calls.length > 1) throw Error("private adapter details");
      return { note: "sent" };
    },
  });
  assert.deepEqual(await client.send({ key, text: "Hi", reply: "b" }), { note: "sent" });
  assert.deepEqual(calls, [{ text: "Hi", replyToMessageID: "b" }]);
  await assert.rejects(client.send({ key, text: "Again" }), { message: "SEND_FAILED" });
  assert.equal(calls.length, 2);
});

test("SDK rejects cleartext remote URLs and cancels slow requests", async () => {
  assert.throws(() => httpTransport({ baseUrl: "http://example.org", token: "x" }), PingVelaError);
  const client = new PingVela(httpTransport({
    baseUrl: "https://example.org", token: "x", timeoutMs: 5,
    fetch: (_, { signal }) => new Promise((_, reject) => signal.addEventListener("abort", reject)),
  }));
  await assert.rejects(client.status(), { code: "TIMEOUT" });
});
