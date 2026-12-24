import test from "node:test";
import assert from "node:assert/strict";
import { once } from "node:events";
import { createHmac, randomBytes } from "node:crypto";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { mkdtempSync, rmSync, existsSync, readFileSync } from "node:fs";
import { PingVelaAccounts, httpTransport } from "@pingvela/sdk";
import { createAccountGateway, accountTransport } from "./accounts.mjs";
import { createHost } from "../runtime/host.mjs";

async function setup(t, invoke) {
  const dir = mkdtempSync(join(tmpdir(), "pingvela-accounts-"));
  const masterKey = randomBytes(32);
  const runtime = await createHost({ dir, masterKey }, () => ({
    call: invoke, async close() {},
  }));
  const token = randomBytes(32).toString("hex");
  const server = createAccountGateway(runtime, { token, allowSend: true });
  t.after(async () => {
    await new Promise(resolve => server.close(resolve));
    await runtime.close();
    rmSync(dir, { recursive: true, force: true });
  });
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  const baseUrl = "http://127.0.0.1:" + server.address().port;
  const client = new PingVelaAccounts(httpTransport({ baseUrl, token }));
  return { runtime, client, masterKey };
}

test("two MAX accounts, same chat ID, independent history and login lifecycle", async t => {
  const { runtime, client } = await setup(t, async (_, action, fields) =>
    action === "answer" && fields.password ? { step: "ready" } : { wait: true });
  const a = await client.create("MAX");
  const b = await client.create("MAX");
  assert.deepEqual(await client.list(), [a, b]);
  const first = client.account(a.id);
  const second = client.account(b.id);
  assert.equal((await first.auth()).wait, true);
  assert.equal((await first.auth("answer", { password: "example" })).step, "ready");
  await assert.rejects(second.auth("answer", {}), { status: 400 });
  for (const { id } of [a, b]) {
    const store = runtime.get(id).store;
    const k = store.chat("MAX", "same", "111", "Title", 1);
    store.msg(k, "1", 1, "A", id);
  }
  const [chat] = await first.chats();
  assert.equal((await first.messages(chat.key))[0].body, a.id);
  assert.equal((await second.messages(chat.key))[0].body, b.id);
  await first.markRead(chat.key, chat.lastId);
  assert.equal((await first.chats())[0].unread, 0);
  assert.equal((await second.chats())[0].unread, 1);
  await first.auth("forget");
  assert.deepEqual(await first.chats(), []);
  assert.equal((await second.chats()).length, 1);
  await first.remove();
  await assert.rejects(first.status(), { status: 404 });
  assert.deepEqual(await client.list(), [b]);
  await assert.rejects(client.create("unknown"), { status: 400 });
});

test("media passes as bytes, local paths and malformed bodies are refused", async t => {
  let scratch;
  const { runtime, client } = await setup(t, async (op, chat, input) => {
    assert.equal(op, "action");
    if (input.op === "upload") {
      scratch = input.file;
      assert.equal(readFileSync(scratch, "utf8"), "пример");
      return { note: "ok" };
    }
    if (input.op === "react") return { note: "reacted" };
    return Buffer.from("пример");
  });
  const { id } = await client.create("Telegram");
  const store = runtime.get(id).store;
  const key = store.chat("Telegram", "123", "1", "Chat");
  store.msg(key, "1", 123, "A", "B");
  const api = client.account(id);
  const base64 = Buffer.from("пример").toString("base64");
  assert.deepEqual(await api.download(key, "1"), { base64 });
  assert.deepEqual(await api.avatar(key), { base64 });
  assert.equal((await api.react(key, "1", "👍")).note, "reacted");
  assert.equal((await api.upload({ key, name: "пример.txt", base64 })).note, "ok");
  assert.equal(existsSync(scratch), false);
  for (const name of ["../a", "C:\\b", "CON.txt", "..", "a/b"])
    await assert.rejects(api.upload({ key, name, base64 }), { status: 400 });
  await assert.rejects(api.upload({ key, name: "a", base64: "!!" }), { status: 400 });
});

test("a slot cannot be removed mid-send", async t => {
  const { promise, resolve } = Promise.withResolvers();
  const { runtime, client } = await setup(t, () => promise);
  const { id } = await client.create("WhatsApp");
  const key = runtime.get(id).store.chat("WhatsApp", "1", "2", "Test");
  const api = new PingVelaAccounts(accountTransport(runtime, { allowSend: true })).account(id);
  const sending = api.send({ key, text: "Hello" });
  await assert.rejects(api.remove(), { status: 409 });
  await assert.rejects(client.account(id).remove(), { status: 409 });
  resolve({ note: "ok" });
  await sending;
  await api.remove();
});

test("changes observes separate SQLite connections, local reads and same-time incoming messages", async t => {
  const { runtime, client, masterKey } = await setup(t, async () => ({ note: "ok" }));
  const { id } = await client.create("Telegram");
  const api = client.account(id);
  const { default: tricore } = await import("../tricore/index.cjs");
  const writer = tricore.openStore("live", false, runtime.get(id).store.dir, {key:createHmac("sha256",masterKey).update("slot:"+id).digest()});
  const key = writer.chat("Telegram", "A", "B", "Друзья", 1);
  try {
    const initial = await api.changes();
    assert.equal(initial.changed, true);
    assert.deepEqual(await api.changes({ since: initial.cursor, waitMs: 15 }),
      { changed: false, cursor: initial.cursor });
    const waiting = api.changes({ since: initial.cursor, waitMs: 2000 });
    setTimeout(() => writer.msg(key, "m1", 500, "Анна", "Первое"), 30);
    const received = await waiting;
    assert.equal(received.changed, true);
    assert.notEqual(received.cursor, initial.cursor);
    await api.markRead(key, "m1");
    assert.equal((await api.changes({ since: received.cursor })).changed, true);
    writer.msg(key, "m2", 500, "Анна", "Второе");
    await assert.rejects(api.markRead(key, "m1", true), { status: 409, code: "CHANGED_CHAT" });
    assert.equal((await api.chats({ unread: true }))[0].lastId, "m2");
    await assert.rejects(api.changes({ waitMs: 20001 }), { status: 400 });
    writer.db.close();
    const cursor = (await api.changes()).cursor;
    const pending = api.changes({ since: cursor, waitMs: 2000 });
    await new Promise(resolve => setTimeout(resolve, 30));
    await api.remove();
    await assert.rejects(pending, error => [404, 409].includes(error.status));
  } finally { if (writer.db.isOpen) writer.db.close(); }
});

test("voice uploads are typed and the gateway preserves bytes and duration", async t => {
  const { mediaBytes, mediaBase64 } = await import("@pingvela/sdk");
  const bytes = Buffer.alloc(65542);
  bytes.write("OggS");
  bytes[5] = 2;
  bytes[37] = 1;
  bytes[26] = 1;
  bytes[27] = 19;
  bytes.write("OpusHead", 28);
  const base64 = mediaBase64(bytes);
  assert.deepEqual(Buffer.from(mediaBytes({ base64 })), bytes);
  let uploads = 0;
  const { runtime, client } = await setup(t, async (_, chat, input) => {
    uploads++;
    assert.equal(input.duration, 4);
    assert.equal(input.kind, "voice");
    assert.deepEqual(readFileSync(input.file), bytes);
    return { note: "ok" };
  });
  const { id } = await client.create("WhatsApp");
  const api = client.account(id);
  const key = runtime.get(id).store.chat("WhatsApp", "123", "1", "Мама");
  const voice = { key, kind: "voice", duration: 4, name: "запись.ogg", base64 };
  await api.upload(voice);
  await assert.rejects(api.upload({ ...voice, duration: 0 }), { code: "INVALID_MEDIA" });
  await assert.rejects(api.upload({ ...voice, base64: "YWJjZA==" }), { code: "INVALID_VOICE" });
  assert.equal(uploads, 1);
});
