const { test } = require("node:test"),
  assert = require("node:assert/strict");
const { TriCore, openStore } = require("../index.cjs");
const fs = require("fs"),
  os = require("os"),
  path = require("path");
function fixture() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "tri-manage-"));
  const d = openStore("live", false, dir, { plaintextFixture: true }),
    core = new TriCore(d);
  const k = d.chat("WhatsApp", "a", "123", "Alex", 3);
  d.msg(k, "1", 1000, "Alex", "secret");
  core.allow(k, true);
  return { dir, d, core, k };
}
test("reading is local unless explicit; stale counters stay cleared until another message", async () => {
  const { core, k, d } = fixture();
  let calls = 0;
  core.register("WhatsApp", {
    call() {},
    close() {},
    markRead: async (c) => {
      calls++;
      assert.equal(c.lastId, "1");
    },
  });
  await core.manage("markRead", { k, lastId: "1" });
  assert.equal(calls, 0);
  d.chat("WhatsApp", "a", "123", "Alex", 3);
  assert.equal(core.chats({ unread: true }).length, 0);
  await core.manage("markRead", { k, lastId: "1", remote: true });
  assert.equal(calls, 1);
  d.msg(k, "2", 1001, "Alex", "new");
  assert.equal(core.chats({ unread: true }).length, 1);
  await core.close();
});
test("local removal clears details, grants and draft; old history stays removed after restart", async () => {
  const { dir, d, core, k } = fixture();
  const other = d.chat("WhatsApp", "b", "123", "Alex", 1);
  d.msg(other, "1", 1000, "Alex", "keep");
  d.reaction(k, "1", "a", "👍", 1100);
  d.db.exec("create table compositions(k text primary key,payload blob)");
  d.run("insert into compositions values(?,?)", k, "draft");
  await core.manage("deleteChat", { k, lastId: "1" });
  for (const tab of ["chats", "msgs", "compositions", "reactions"])
    assert.equal(d.all("select 1 from " + tab + " where k=?", k).length, 0);
  await core.close();
  const store = openStore("live", false, dir, { plaintextFixture: true }),
    again = new TriCore(store);
  store.chat("WhatsApp", "a", "123", "Alex", 3);
  store.msg(k, "1", 1000, "Alex", "secret");
  assert.deepEqual(
    again.chats().map((c) => c.k),
    [other],
  );
  assert.equal(again.search("secret").length, 0);
  store.msg(k, "2", Date.now() + 1000, "Alex", "new");
  assert.equal(again.chats()[0].allowed, 0);
  assert.equal(again.messages(k).length, 1);
  await again.close();
});
test("remote failure and concurrent incoming messages preserve local history", async () => {
  const { core, k, d } = fixture();
  let calls = 0;
  core.register("WhatsApp", {
    call() {},
    close() {},
    async deleteChat(c) {
      calls++;
      if (calls === 1) throw Error();
      d.msg(k, "2", 2000, "Alex", "incoming");
    },
  });
  await assert.rejects(
    core.manage("deleteChat", { k, lastId: "wrong", remote: true }),
  );
  assert.equal(calls, 0);
  for (let i = 0; i < 2; i++)
    await assert.rejects(
      core.manage("deleteChat", { k, lastId: "1", remote: true }),
    );
  assert.equal(core.messages(k).length, 2);
  await core.close();
});

test("MAX logout and offline restart hide old account including search and history until reauthentication", async () => {
  const { core, d, dir } = fixture();
  const max = require("../adapters/max.cjs")(d, dir, {});
  core.register("MAX", max);
  const a = d.chat("MAX", "1", "42", "A", 1);
  d.msg(a, "m", 11, "A", "forwarded text", {
    forward: { author: "News" },
    card: { url: "https://example.org", title: "News" },
    files: [{ kind: "photo", index: -1 }],
  });
  await core.auth("MAX", "forget");
  assert.equal(core.messages(a).length, 0);
  assert.equal(core.chats({ query: "forwarded" }).length, 0);
  assert.equal(core.chats().length, 1);
  await core.close();
  const next = new TriCore(openStore("live", false, dir, { plaintextFixture: true }));
  try {
    assert.equal(next.messages(a).length, 0);
    next.store.activateMax("2");
    const b = next.store.chat("MAX", "2", "42", "B", 0);
    next.store.msg(b, "m", 11, "B", "unrelated");
    assert.equal(next.messages(a).length, 0);
    next.store.activateMax("1");
    assert.equal(next.messages(b).length, 0);
    const [m] = next.messages(a);
    assert.equal(m.forward.author, "News");
    assert.equal(m.card.host, "example.org");
    assert.equal(m.files[0].index, -1);
  } finally {
    await next.close();
  }
});
