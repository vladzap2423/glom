const { test } = require("node:test");
const assert = require("node:assert/strict");
const { TriCore, openStore } = require("..");
const { restore, inspect } = require("../snapshot.cjs");
const { wa, telegram, collect, maxBytes } = require("../content.cjs");
const actions = require("../adapters/assets.cjs");
test("Telegram catch-up crosses twelve pages and replay keeps unique IDs", async () => {
  const history = require("../adapters/td-history.cjs");
  const d = openStore("live", false, root(), { plaintextFixture: true });
  const k = d.chat("Telegram", "me", "1", "chat", 0);
  const invoke = async ({ from_message_id }) => ({
    messages:
      from_message_id === 1
        ? []
        : [{ id: from_message_id ? from_message_id - 1 : 15 }],
  });
  const save = (m) => d.msg(k, String(m.id), m.id, "fixture", "text");
  await history(d, k, 1, invoke, save, () => false);
  await history(d, k, 1, invoke, save, () => false);
  assert.equal(d.all("select count(*) n from msgs")[0].n, 15);
  assert.equal(d.all("select gap from chats")[0].gap, 0);
  d.db.close();
});
const fs = require("node:fs"),
  path = require("node:path"),
  os = require("node:os");
const root = () => fs.mkdtempSync(path.join(os.tmpdir(), "tri-features-"));
test("backup with open WAL restores into new database, no permissions", async () => {
  const d = openStore("live", false, root(), { plaintextFixture: true }),
    core = new TriCore(d);
  const k = d.chat("X", "account", "chat", "title", 1);
  core.allow(k, true);
  d.msg(k, "1", 100, "test", "hello");
  const snapshot = core.backup(root());
  d.msg(k, "2", 101, "test", "new");
  assert.equal(inspect(snapshot.file), 1);
  assert.throws(() => restore(snapshot.file, d.dir, "live"));
  assert.throws(() => restore(snapshot.file, root(), "demo"));
  const dest = root();
  restore(snapshot.file, dest, "live");
  const copy = new TriCore(openStore("live", true, dest));
  assert.equal(copy.chats()[0].allowed, 0);
  assert.equal(copy.messages(k).length, 1);
  assert.equal(core.messages(k).length, 2);
  await copy.close();
  await core.close();
});
test("metadata, quotes, reaction ordering and secret isolation", async () => {
  const d = openStore("live", false, root(), { plaintextFixture: true }),
    core = new TriCore(d);
  const k = d.chat("WhatsApp", "a", "room", "T", 1);
  d.status("WhatsApp", "ok", 100);
  const m = wa({
    audioMessage: {
      ptt: true,
      mediaKey: "secret",
      url: "https://test",
      seconds: 11,
      contextInfo: { stanzaId: "one" },
    },
  });
  d.msg(k, "one", 1, "A", "original");
  d.msg(k, "two", 2, "B", "voice", m.meta);
  d.reaction(k, "two", "a", "🔥", 200);
  d.reaction(k, "two", "a", "👍", 100);
  const top = core.messages(k)[0];
  assert.equal(top.quote.body, "original");
  assert.equal(top.files[0].kind, "voice");
  assert.equal(top.reactions[0].emoji, "🔥");
  assert(!JSON.stringify(top).includes("secret"));
  assert(!d.all("select meta from details")[0].meta.includes("https"));
  assert.equal(core.diagnostics()[0].messages, 2);
  d.reaction(k, "two", "a", "", 201);
  assert.equal(core.messages(k)[0].reactions.length, 0);
  await core.close();
});
test("local Baileys excludes nested single-view content", async () => {
  const b = await import("../../vendor/baileys/lib/index.js");
  const view = {
    ephemeralMessage: {
      message: { viewOnceMessageV2: { message: { imageMessage: {} } } },
    },
  };
  assert.equal(
    b.normalizeMessageContent(view, { skipViewOnce: true }),
    undefined,
  );
  assert.equal(
    wa({ stickerMessage: { fileLength: 300 } }).meta.files[0].kind,
    "sticker",
  );
});
test("Telegram voice, avatar and file routing with fixture client", async () => {
  const item = telegram({
    content: {
      _: "messageVoiceNote",
      voice_note: { voice: { id: 4 }, duration: 3 },
    },
  });
  assert.equal(item.file.id, 4);
  const sent = [];
  const client = Object.assign(new (require("node:events").EventEmitter)(), {
    async invoke(x) {
      if (x._ === "getChat") return { id: 20 };
      sent.push(x);
      return { id: 11, chat_id: 20, is_outgoing: true };
    },
  });
  await actions.td(
    client,
    { id: "20" },
    { id: "10", op: "react", emoji: "🔥" },
  );
  assert.equal(sent[0].message_id, 10);
  await actions.td(
    client,
    { id: "20" },
    { op: "upload", file: "file.jpg", caption: "test" },
  );
  assert.equal(sent[1].input_message_content._, "inputMessagePhoto");
  await assert.rejects(actions.td(client, { id: "20" }, { op: "avatar" }));
});
test("reject wrong chat, oversized and restricted actions", async () => {
  const d = openStore("live", false, root(), { plaintextFixture: true }),
    core = new TriCore(d);
  const k = d.chat("X", "me", "1", "title", 0);
  d.msg(k, "message", 1, "me", "hi");
  let calls = 0;
  core.register("X", {
    async call() {
      return {};
    },
    close() {},
    async action(c, p) {
      calls++;
      return p;
    },
  });
  await assert.rejects(core.action("react", { k, id: "other", emoji: "👍" }));
  await assert.rejects(
    core.action("react", { k, id: "message", emoji: "other" }),
  );
  await assert.rejects(
    core.action("download", { k, id: "message", index: -1 }),
  );
  await assert.rejects(core.action("upload", { k, file: "relative" }));
  await assert.rejects(collect([Buffer.alloc(maxBytes), Buffer.from("x")]));
  await core.action("react", { k, id: "message", emoji: "👍" });
  assert.equal(calls, 1);
  await core.close();
});
test("WhatsApp reactions bind to local quote key", async () => {
  const c = { id: "a", k: "k" };
  const sock = {
    async sendMessage(id, p) {
      assert.equal(id, c.id);
      return p;
    },
    record() {},
  };
  await assert.rejects(
    actions.wa(sock, c, { id: "m", op: "react" }, async () =>
      JSON.stringify({ remoteJid: "other", id: "m" }),
    ),
  );
  await actions.wa(sock, c, { id: "m", op: "react", emoji: "🔥" }, async () =>
    JSON.stringify({ remoteJid: "a", id: "m" }),
  );
});
