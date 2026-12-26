import { DatabaseSync } from "node:sqlite";
import assert from "node:assert/strict";
import { test } from "node:test";
import { existsSync, mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { randomBytes } from "node:crypto";
import { createHost } from "./host.mjs";
import { openRuntime } from "./index.mjs";

function fixture(t, currentRuntime) {
  const dir = mkdtempSync(join(tmpdir(), "pingvela-runtime-"));
  t.after(async () => {
    await currentRuntime()?.close();
    rmSync(dir, { recursive: true, force: true, maxRetries: 3 });
  });
  return { dir, masterKey: randomBytes(32) };
}

test("isolates same-provider accounts and restores their registry and data", async (t) => {
  let runtime;
  const options = fixture(t, () => runtime);
  const started = [];
  const launch = ({ dir, source, key }) => {
    const config = { dir, source, key, closed: false };
    started.push(config);
    let status;
    return {
      async close() { config.closed = true; },
      async call(op, action, fields) {
        assert.equal(op, "call");
        assert.ok(!config.closed);
        if (action === "begin") status = { fields: [{ id: "password", label: "Password" }] };
        if (action === "answer") {
          const vault = new DatabaseSync(join(dir, "private.sqlite"));
          vault.exec("create table secrets(k text primary key,v blob)");
          vault.close();
          status = { note: fields.password };
        }
        return status;
      },
    };
  };
  runtime = await createHost(options, launch);
  const a = await runtime.create("Telegram");
  const b = await runtime.create("Telegram");
  assert.notEqual(a.id, b.id);
  assert.notDeepEqual(started[0].key, started[1].key);
  assert.deepEqual(runtime.list(), [a, b]);
  assert.deepEqual(runtime.get(b.id).sources(), [{ source: "Telegram", send: true }]);
  runtime.get(a.id).store.chat("Telegram", "123", "456", "one", 0);
  assert.equal(runtime.get(b.id).chats().length, 0);
  assert.ok((await runtime.auth(a.id, "begin")).fields);
  await runtime.auth(a.id, "answer", { password: "A" });
  await runtime.auth(b.id, "answer", { password: "B" });
  assert.equal((await runtime.auth(a.id, "poll")).note, "A");
  await assert.rejects(createHost(options, launch), /already open/);
  await runtime.close();
  assert.ok(started.every((entry) => entry.closed));

  await assert.rejects(createHost({ ...options, masterKey: randomBytes(32) }, launch), /Invalid runtime master key/);
  runtime = await createHost(options, launch);
  assert.deepEqual(runtime.list(), [a, b]);
  assert.equal(runtime.get(a.id).chats()[0].title, "one");
  assert.deepEqual(started[0].key, started[2].key);
  const original = runtime.get(a.id);
  await runtime.auth(a.id, "forget");
  assert.equal(runtime.get(a.id), original);
  assert.deepEqual(original.chats(), []);
  assert.equal(existsSync(join(options.dir, a.id, "private.sqlite")), false);
  assert.equal(existsSync(join(options.dir, b.id, "private.sqlite")), true);
  assert.equal((await runtime.auth(a.id, "poll")).note, undefined);
  await runtime.remove(b.id);
  assert.equal(runtime.get(b.id), undefined);
  assert.equal(existsSync(join(options.dir, b.id)), false);
  await runtime.close();
  runtime = await createHost(options, launch);
  assert.deepEqual(runtime.list(), [a]);
});

test("starts each real adapter with an empty slot without signing in", async (t) => {
  let runtime;
  runtime = await openRuntime(fixture(t, () => runtime));
  for (const source of ["Telegram", "WhatsApp", "MAX"]) {
    const slot = await runtime.create(source);
    assert.deepEqual(await runtime.auth(slot.id, "poll"), { source });
    assert.equal((await runtime.auth(slot.id, "forget")).source, source);
    assert.deepEqual(await runtime.auth(slot.id, "poll"), { source });
  }
});

test("two Telegram slots independently request API keys offline", async (t) => {
  let runtime;
  runtime = await openRuntime(fixture(t, () => runtime));
  const slots = await Promise.all([runtime.create("Telegram"), runtime.create("Telegram")]);
  const states = await Promise.all(slots.map(({ id }) => runtime.auth(id, "begin")));
  for (const state of states) {
    assert.equal(state.step, "keys");
    assert.deepEqual(state.fields.map(({ id }) => id), ["apiId", "apiHash"]);
  }
  await runtime.auth(slots[0].id, "forget");
  assert.equal((await runtime.auth(slots[0].id, "poll")).step, undefined);
  assert.equal((await runtime.auth(slots[1].id, "poll")).step, "keys");
});
