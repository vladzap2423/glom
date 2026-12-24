const assert = require("node:assert/strict");
const { EventEmitter } = require("node:events");
const { test } = require("node:test");
const commands = require("../adapters/commands.cjs");
const send = require("../adapters/td-send.cjs");

const chat = (s, a, id) => ({ s, a, id, k: JSON.stringify([s, a, id]) });

test("command capabilities match the provider and forwarding respects the account", () => {
  const from = chat("Telegram", "1", "3");
  const other = chat("Telegram", "2", "4");
  assert.throws(() => commands.check(from, { op: "forward", to: other }, from.s, from.a));
  assert.doesNotThrow(() => commands.check(from, { op: "forward", to: chat(from.s, from.a, "4") }, from.s, from.a));
  assert.deepEqual(commands.capabilities("toString"), []);
  assert.equal(commands.capabilities("MAX").includes("sendLocation"), false);
  assert.equal(commands.capabilities("WhatsApp").includes("forward"), false);
});

test("TDLib waits for each outgoing message including updates received before invocation returns", async () => {
  const client = new EventEmitter();
  const outgoing = (id) => ({ id, chat_id: 3, is_outgoing: true });
  const update = (id, confirmed) => client.emit("update", {
    _: confirmed ? "updateMessageSendSucceeded" : "updateMessageSendFailed",
    old_message_id: id,
    message: outgoing(id + 100),
  });
  const request = { _: "sendMessageAlbum", chat_id: 3 };
  let fail = false;
  client.invoke = async ({ _ }) => {
    if (_ === "getChat") return { id: 3 };
    update(4, true);
    queueMicrotask(() => update(5, !fail));
    return { messages: [4, 5].map((id) => ({
      ...outgoing(id), sending_state: { _: "messageSendingStatePending" },
    })) };
  };
  assert.deepEqual((await send.batch(client, request, 2)).map((m) => m.id), [104, 105]);
  fail = true;
  await assert.rejects(send.batch(client, request, 2), /Unconfirmed/);
  assert.equal(client.listenerCount("update"), 0);
});

test("WhatsApp edits require an outgoing key for this chat and an unchanged session", async () => {
  const c = chat("WhatsApp", "1", "123@s.whatsapp.net");
  const edits = [];
  const socket = {
    async sendMessage(id, contents) {
      edits.push(contents);
      return { key: { id: "ack", remoteJid: id, fromMe: true } };
    },
  };
  const request = { op: "edit", id: "original", text: "edited" };
  const key = { id: request.id, fromMe: true, remoteJid: c.id };
  await assert.rejects(commands.whatsapp(socket, c, request, async () =>
    JSON.stringify({ ...key, remoteJid: "456@s.whatsapp.net" }), 1, () => true));
  const read = async () => JSON.stringify(key);
  await assert.rejects(commands.whatsapp(socket, c, request, read, 1, () => false));
  assert.deepEqual(edits, []);
  await commands.whatsapp(socket, c, request, read, 1, () => true);
  assert.deepEqual(edits, [{ edit: key, text: request.text }]);
});

test("remote deletion removes cached data and stale history cannot revive it", (t) => {
  const fs = require("node:fs");
  const dir = fs.mkdtempSync(require("node:path").join(require("node:os").tmpdir(), "pv-commands-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const open = require("../store.cjs");
  const store = open("live", false, dir, { plaintextFixture: true });
  const k = store.chat("Telegram", "1", "3", "Example", 0);
  store.msg(k, "20", 12, "Someone", "Before delete", { reactions: [{ emoji: "👍", count: 1 }] });
  store.reaction(k, "20", "participant", "👍", 13);
  store.removeMessages(k, ["20"]);
  store.db.close();

  const restored = open("live", false, dir, { plaintextFixture: true });
  try {
    restored.msg(k, "20", 12, "Someone", "Stale edit", { reactions: [{ emoji: "👍", count: 1 }] });
    restored.reaction(k, "20", "participant", "👍", 14);
    restored.msg(k, "21", 15, "Someone", "Another message", {});
    assert.deepEqual(restored.all("select id from msgs where k=?", k).map(({ id }) => id), ["21"]);
    assert.deepEqual(restored.all("select * from details where k=? and id='20'", k), []);
    assert.deepEqual(restored.all("select * from reactions where k=? and id='20'", k), []);
  } finally {
    restored.db.close();
  }
});
