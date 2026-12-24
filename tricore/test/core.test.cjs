const { test } = require("node:test");
const assert = require("node:assert/strict");
const { TriCore, openStore, keyOf } = require("..");
const fs = require("fs"),
  os = require("os"),
  path = require("path");
const root = () => fs.mkdtempSync(path.join(os.tmpdir(), "tricore-"));
test("TDLib sends only to the verified chat and waits for its own final ID", async () => {
  const send = require("../adapters/td-send.cjs");
  const client = new (require("node:events").EventEmitter)();
  const request = {_: "sendMessage", chat_id: 7};
  let count = 0;
  client.invoke = async req => {
    if (req._ === "getChat") return {id: 7};
    count++;
    const message = {id: 89, chat_id: 7, is_outgoing: true};
    const success = {_: "updateMessageSendSucceeded", old_message_id: 12, message};
    client.emit("update", {...success, message: {...message, chat_id: 8}});
    client.emit("update", {...success, old_message_id: 13});
    if (count === 1) client.emit("update", success);
    if (count === 2) setImmediate(()=>client.emit("update", {...success, _: "updateMessageSendFailed"}));
    return {...message, id: 12, sending_state: {_: "messageSendingStatePending"}};
  };
  await assert.rejects(send(client, {...request, chat_id:8}));
  assert.equal(count, 0);
  assert.equal((await send(client, request)).id, 89);
  await assert.rejects(send(client, request));
  await assert.rejects(send(client, request, 10));
  assert.equal(count, 3);
  assert.equal(client.listenerCount("update"),0);
});
const stub = {
  async call() {
    return { wait: true };
  },
  close() {},
};
test("accounts, events, stable cursors, grants and offline reload", async () => {
  const dir = root(),
    d = openStore("live", false, dir, { plaintextFixture: true }),
    core = new TriCore(d);
  const k = d.chat("X", "a", "7", "Анна", 3),
    k2 = d.chat("X", "b", "7", "Анна", 0);
  assert.equal(k, keyOf("X", "a", "7"));
  assert.notEqual(k, k2);
  core.allow(k, true);
  d.chat("X", "a", "7", "Анна", 4);
  d.status("X", "ok", 500);
  d.status("X", "offline");
  for (let i = 0; i < 5; i++) d.msg(k, "" + i, 100, "test", "Привет " + i);
  const first = core.messages(k, { take: 2 });
  d.msg(k, "3", 100, "test", "Исправлено");
  const second = core.messages(k, { take: 3, before: first.at(-1) });
  assert.deepEqual(
    [...first, ...second].map((x) => x.id),
    ["4", "3", "2", "1", "0"],
  );
  assert.equal(core.messages(k, { query: "ИСПРАВЛЕНО" }).length, 1);
  assert.equal(core.chats({ unread: true })[0].allowed, 1);
  assert.equal(core.chats({ query: "АННА" }).length, 2);
  assert.equal(core.search("привет").length, 4);
  assert.throws(() => core.messages(k, { take: 9999 }));
  await core.close();
  const reopened = new TriCore(openStore("live", false, dir, { plaintextFixture: true }));
  assert.equal(reopened.messages(k).length, 5);
  assert.equal(reopened.status()[0].t, 500);
  assert.equal(reopened.chats()[1].allowed, 0);
  await reopened.close();
});
test("new adapter, failure isolation and no double send", async () => {
  const d = openStore("live", false, root(), { plaintextFixture: true }),
    core = new TriCore(d);
  let finish,
    n = 0;
  const k = d.chat("Example", "me", "c", "Example", 0);
  core.register("Example", {
    ...stub,
    send(c, p) {
      assert.equal(c.a, "me");
      assert.equal(p.text, "hi");
      n++;
      return new Promise((ok) => (finish = ok));
    },
  });
  core.register("Offline", {
    ...stub,
    call() {
      throw Error();
    },
  });
  await assert.rejects(core.auth("Offline"));
  assert.equal((await core.auth("Example")).wait, true);
  assert.throws(() => core.register("Example", stub));
  await assert.rejects(core.send({ k, text: "hi", reply: "unknown" }));
  const one = core.send({ k, text: " hi " });
  await assert.rejects(core.send({ k, text: "hi" }));
  finish({ note: "accepted" });
  await one;
  assert.equal(n, 1);
  await core.close();
});
test("demo prohibits sending and uses a separate database", async () => {
  const dir = root(),
    core = new TriCore(openStore("demo", false, dir), { readOnly: true });
  assert.equal(core.chats().length, 6);
  await assert.rejects(core.send({ k: core.chats()[0].k, text: "no" }));
  await core.close();
  const d = openStore("live", false, dir, { plaintextFixture: true });
  assert.equal(d.all("select * from chats").length, 0);
  d.db.close();
});
test("vault enforces source scope and transactional writes", () => {
  const vault = require("../vault.cjs")(root(), {
    encryptString: (v) => Buffer.from(v),
    decryptString: (v) => v.toString(),
  });
  vault.run("Telegram", "write", [["telegram", "fixture"]]);
  assert.throws(() => vault.run("WhatsApp", "read", "telegram"));
  assert.throws(() =>
    vault.run("Telegram", "write", [
      ["telegram", "changed"],
      ["wa", "bad"],
    ]),
  );
  assert.equal(vault.run("Telegram", "read", "telegram"), "fixture");
  vault.close();
});
test("100k artificial messages, bounded pages and Cyrillic search", async () => {
  const d = openStore("live", false, root(), { plaintextFixture: true }),
    core = new TriCore(d);
  const k = d.chat("Example", "me", "1", "Test", 1);
  d.db
    .prepare(
      "with recursive n(i) as(values(1) union all select i+1 from n where i<100000) insert into msgs select ?,cast(i as text),i,'X',case when i=7 then 'Проверка' else 'Text' end from n",
    )
    .run(k);
  assert.equal(core.chats({ query: "ПРОВЕРКА" }).length, 1);
  assert.equal(core.messages(k).length, 60);
  assert.equal(core.messages(k)[0].id, "100000");
  assert.equal(core.search("проверка")[0].id, "7");
  await core.close();
});
test("reader sees commits and invalidates search cache without loading entire history", async () => {
  const dir = root(),
    d = openStore("live", false, dir, { plaintextFixture: true }),
    pages = require("../pages.cjs")("live", dir);
  try {
    const k = d.chat("X", "account", "id", "Example", 0);
    const p = { key: k, query: "", offset: 0 };
    for (let i = 1; i <= 130; i++)
      d.msg(k, String(i), i, "Fixture", i === 1 ? "Редкость" : "Сообщение");
    const first = (await pages.read("view", p)).chats[0].history;
    assert.equal(first.length, 60);
    assert.equal(
      (await pages.read("history", { k, before: first.at(-1), query: "" }))[0]
        .id,
      "70",
    );
    assert.equal(
      (await pages.read("view", { ...p, query: "РЕДКОСТЬ" })).chats[0]
        .history[0].id,
      "1",
    );
    d.msg(k, "131", 131, "Fixture", "Обновление");
    assert.equal((await pages.read("view", p)).chats[0].history[0].id, "131");
  } finally {
    await pages.close();
    d.db.close();
  }
});

test("WebK previews, full messages, duplicate updates and account isolation", async () => {
  const d = openStore("live", false, root(), { plaintextFixture: true }),
    core = new TriCore(d);
  const { sync } = require("../adapters/webk.cjs");
  const page = {
    rows: [
      { id: "-11", title: "Chat", n: 1, clock: "12:00", preview: "example" },
    ],
    messages: [],
  };
  try {
    sync(d, "web-one", page);
    const [chat] = core.chats();
    assert.equal(chat.preview, "example");
    assert.equal(core.messages(chat.k).length, 0);
    page.messages.push({
      peer: "-11",
      id: "33",
      author: "A",
      body: "complete",
      t: 1000,
    });
    sync(d, "web-one", page);
    sync(d, "web-one", page);
    assert.equal(core.messages(chat.k).length, 1);
    await core.manage("markRead", { k: chat.k, lastId: "33", remote: false });
    sync(d, "web-one", page);
    assert.equal(core.chats()[0].n, 0);
    page.rows[0].preview = "changed";
    sync(d, "web-one", page);
    assert.equal(core.chats()[0].n, 1);
    sync(d, "web-two", page);
    assert.equal(core.chats().length, 2);
  } finally {
    await core.close();
  }
});
