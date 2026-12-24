import assert from "node:assert/strict";
import { randomBytes } from "node:crypto";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import openStore from "../tricore/store.cjs";
import { exportHistory, restoreHistory } from "./backup.mjs";

function fixture(t) {
  const dir = mkdtempSync(join(tmpdir(), "pingvela-backup-"));
  const origin = openStore("live", false, join(dir, "origin"), { plaintextFixture: true });
  const destination = openStore("live", false, join(dir, "destination"), { plaintextFixture: true });
  t.after(() => {
    origin.db.close();
    destination.db.close();
    rmSync(dir, { recursive: true, force: true });
  });
  const options = { source: "Telegram", account: "100", key: randomBytes(32) };
  return { origin, destination, options };
}

test("encrypted history round trip includes only the selected account's visible history", (t) => {
  const { origin, destination, options } = fixture(t);
  const k = origin.chat("Telegram", "100", "3", "First chat", 1);
  const other = origin.chat("Telegram", "101", "3", "Other account", null);
  const hidden = origin.chat("Telegram", "100", "4", "Hidden chat", null);
  origin.msg(k, "1", 10, "Alice", "A private message", { reply: "4" });
  origin.msg(other, "1", 10, "Bob", "Other account's private message");
  origin.msg(hidden, "1", 10, "Charlie", "Hidden private message");
  origin.run("insert into removed_chats values(?,?,1)", hidden, 10);
  origin.reaction(k, "1", "Alice", "👍", 11);
  origin.run("update chats set allowed=1,gap=1 where k=?", k);
  origin.run("insert into drafts values(?,?)", k, "A draft");
  origin.db.exec("create table outbox(request_id text, body text)");
  origin.run("insert into outbox values(?,?)", "unsent", "Queued message");

  const archive = exportHistory(origin, options);
  assert.notDeepEqual(archive, exportHistory(origin, options));
  assert.equal(archive.includes("First chat"), false);
  assert.equal(archive.includes("A private message"), false);
  assert.deepEqual(restoreHistory(destination, archive, options), { chats: 1, messages: 1 });
  const { title, n, gap, allowed } = destination.all("select * from chats")[0];
  assert.deepEqual({ title, n, gap, allowed }, { title: "First chat", n: 1, gap: 1, allowed: 0 });
  assert.equal(destination.all("select body from msgs")[0].body, "A private message");
  assert.equal(JSON.parse(destination.all("select meta from details")[0].meta).reply, "4");
  assert.equal(destination.all("select emoji from reactions")[0].emoji, "👍");
  assert.deepEqual(destination.all("select * from drafts"), []);
  assert.deepEqual(destination.all("select name from sqlite_master where name='outbox'"), []);
  assert.throws(() => restoreHistory(destination, archive, options), /in use/);
});

test("wrong account, key, and modified archive leave the destination empty", (t) => {
  const { origin, destination, options } = fixture(t);
  origin.chat("Telegram", "100", "3", "First chat", null);
  const archive = exportHistory(origin, options);
  const modified = Buffer.from(archive);
  modified[modified.length - 1] ^= 1;
  assert.throws(() => restoreHistory(destination, modified, options), /authentication/);
  assert.throws(() => restoreHistory(destination, archive, { ...options, key: randomBytes(32) }), /authentication/);
  assert.throws(() => restoreHistory(destination, archive, { ...options, account: "101" }), /account mismatch/);
  assert.throws(() => restoreHistory(destination, archive, { ...options, source: "MAX" }), /account mismatch/);
  assert.deepEqual(destination.all("select * from chats"), []);
});

test("export includes inactive MAX history for the selected account", (t) => {
  const { origin, destination, options } = fixture(t);
  const max = { ...options, source: "MAX" };
  const chat = origin.chat(max.source, max.account, "900", "MAX archive", 0);
  origin.msg(chat, "3", 3, "Ada", "Archived");
  origin.activateMax(null);
  assert.deepEqual(origin.all("select * from chats"), []);
  const archive = exportHistory(origin, max);
  assert.deepEqual(restoreHistory(destination, archive, max), { chats: 1, messages: 1 });
  assert.equal(destination.all("select body from msgs")[0].body, "Archived");
});

test("an invalid history row rolls back the entire import", (t) => {
  const { origin, destination, options } = fixture(t);
  const a = origin.chat("Telegram", "100", "3", "Valid chat", 0);
  const b = origin.chat("Telegram", "100", "4", "Invalid chat", 0);
  origin.msg(a, "1", 10, "Ada", "Valid message");
  origin.run("insert into msgs values(?,?,?,?,?)", b, "1", "invalid time", "Ada", "Unusable row");
  const archive = exportHistory(origin, options);
  assert.throws(() => restoreHistory(destination, archive, options), /timestamp/);
  assert.deepEqual(destination.all("select * from chats"), []);
  assert.deepEqual(destination.all("select * from msgs"), []);
});
