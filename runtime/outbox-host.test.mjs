import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { randomBytes } from "node:crypto";
import { setTimeout as delay } from "node:timers/promises";
import { createHost } from "./host.mjs";

function fixture(t, currentHost) {
  const dir = mkdtempSync(join(tmpdir(), "outbox-host-"));
  t.after(async () => {
    await currentHost()?.close();
    rmSync(dir, { recursive: true, force: true, maxRetries: 3 });
  });
  return { dir, masterKey: randomBytes(32) };
}
test("queued sends require explicit opt-in and verified readiness", async t => {
  let host;
  const options = fixture(t, () => host);
  let ready = false, sends = 0;
  const launch = () => ({
    closed: false,
    async close() { this.closed = true; },
    async call(op) {
      if (op === "isReady") return ready;
      if (op === "send") { sends++; return { note: "sent" }; }
      return { step: "ready" };
    },
  });
  host = await createHost(options, launch);
  let account = await host.create("Telegram");
  let core = host.get(account.id);
  let key = core.store.chat("Telegram", "a", "1", "Chat", 0);
  core.outbox.enqueue({ requestId: "1", key, text: "hello" });
  ready = true;
  core.outbox.flush();
  await delay(10);
  assert.equal(sends, 0);
  await host.close();

  ready = false;
  host = await createHost({ ...options, allowQueuedSend: true }, launch);
  core = host.get(account.id);
  core.outbox.flush();
  await delay(10);
  assert.equal(sends, 0);
  ready = true;
  await delay(850);
  core.outbox.flush();
  await delay(10);
  assert.equal(sends, 1);
  assert.equal(core.outbox.list()[0].state, "sent");
  await host.auth(account.id, "forget");
  assert.deepEqual(core.outbox.list(), []);
});
test("worker replacement invalidates readiness until reverified", async t => {
  let host;
  const options = fixture(t, () => host);
  let workers = [], sends = 0;
  const launch = () => {
    const worker = {
      closed: false, ready: workers.length === 0,
      async close() { this.closed = true; },
      async call(op) {
        if (op === "isReady") return this.ready;
        if (op === "send") { sends++; return { note: "sent" }; }
        return {};
      },
    };
    workers.push(worker);
    return worker;
  };
  host = await createHost({ ...options, allowQueuedSend: true }, launch);
  const account = await host.create("Telegram");
  const core = host.get(account.id);
  const key = core.store.chat("Telegram", "a", "1", "Chat", 0);
  await delay(5);
  workers[0].closed = true;
  await host.auth(account.id, "begin");
  core.outbox.enqueue({ requestId: "1", key, text: "hello" });
  core.outbox.flush();
  await delay(10);
  assert.equal(sends, 0);
  workers[1].ready = true;
  await delay(850);
  core.outbox.flush();
  await delay(10);
  assert.equal(sends, 1);
});
test("supervisor restarts an exited worker without replaying a failed operation",async t=>{
  const workers = [];
  let sends = 0;
  let host;
  host = await createHost(fixture(t, () => host),()=>{
    const worker = {closed:false,close(){this.closed=true;},async call(op){
      if(op==="send") { sends++; this.closed=true; throw Error("disconnected"); }
      return {step:"ready"};
    }};
    workers.push(worker);
    return worker;
  });
  const {id} = await host.create("Telegram");
  const core = host.get(id);
  const k = core.store.chat("Telegram","a","1","Chat");
  await assert.rejects(core.send({k,text:"one"}));
  for(let i=0;i<50 && workers.length===1;i++) await delay(100);
  assert.equal(workers.length,2);
  assert.equal(sends,1);
});
