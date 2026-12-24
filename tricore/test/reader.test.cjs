const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const pages = require("../pages.cjs");

test("global and within-chat searches preserve matches and chat list", async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "tri-reader-test-"));
  const store = require("../store.cjs")("live", false, dir, { plaintextFixture: true });
  const key = store.chat("Telegram", "test", "1", "План поездки", 0);
  const other = store.chat("WhatsApp", "test", "2", "План работы", 0);
  store.msg(key, "a", 100, "А", "План поездки завтра");
  store.msg(key, "b", 200, "А", "Встреча в пятницу");
  store.msg(other, "c", 300, "Б", "План работы");
  store.db.close();
  const reader = pages("live", dir);
  try {
    const all = await reader.read("view", { key, query: "план" });
    assert.equal(all.chats.length, 2);
    const selected = all.chats.find((x) => x.k === key);
    assert.equal(selected.match, "план");
    assert.equal(selected.history.length, 1);
    assert.match(selected.searchPreview, /План поездки/);
    const within = await reader.read("view", {
      key,
      query: "план",
      within: key,
      withinQuery: "пятницу",
    });
    assert.deepEqual(
      within.chats.map((x) => x.k),
      all.chats.map((x) => x.k),
    );
    const thread = within.chats.find((x) => x.k === key);
    assert.equal(thread.match, "пятницу");
    assert.equal(thread.history[0].id, "b");
    const pinned = await reader.read("view", {
      key,
      unread: true,
      pinSelected: true,
    });
    assert.equal(pinned.pinned.k, key);
    assert.equal(pinned.chats.length, 0);
    assert.equal(pinned.pinned.history.length, 2);
    const plain = await reader.read("view", { key, query: "" });
    assert.equal(plain.chats.find((x) => x.k === key).history.length, 2);
  } finally {
    await reader.close();
    fs.rmSync(dir, { recursive: true, force: true });
  }
});
