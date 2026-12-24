import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { randomBytes } from "node:crypto";
import { createHost } from "./host.mjs";

test("managed download cache persists encrypted and expires on edit and deletion", async t => {
  const dir = mkdtempSync(join(tmpdir(), "pingvela-media-"));
  const options = { dir, masterKey: randomBytes(32) };
  const payload = randomBytes(128);
  let online = true, downloads = 0;
  const launch = () => ({
    closed: false,
    close() { this.closed = true; },
    async call(op, chat, request) {
      assert.equal(op, "action");
      assert.equal(request.op, "download");
      downloads++;
      if (!online) throw Error("Offline");
      return payload;
    },
  });
  let host = await createHost(options, launch);
  t.after(async () => {
    await host.close();
    rmSync(dir, { recursive: true, force: true });
  });
  const { id } = await host.create("MAX");
  const store = host.get(id).store;
  const k = store.chat("MAX", "account", "1", "Chat", 0);
  store.msg(k, "1", 1, "Alice", "Message");
  const download = (index = -1) => host.get(id).action("download", { k, id: "1", index });
  assert.deepEqual(await download(), payload);
  assert.deepEqual(await download(), payload);
  assert.equal(downloads, 1);
  await host.close();
  assert.equal(readFileSync(join(dir, id, "live.sqlite")).includes(payload), false);

  online = false;
  host = await createHost(options, launch);
  assert.deepEqual(await download(), payload);
  await assert.rejects(download(1), /Offline/);
  const reopened = host.get(id).store;
  reopened.msg(k, "1", 1, "Alice", "Edited");
  await assert.rejects(download(), /Offline/);
  online = true;
  assert.deepEqual(await download(), payload);
  reopened.removeMessages(k, ["1"]);
  await assert.rejects(download(), /Unknown message/);
  assert.deepEqual(reopened.all("select * from media_cache"), []);
});
