import encrypted from "../tricore/encrypted.cjs";
import { deviceRegistry } from "./devices.mjs";
import enableSearch from "../tricore/search-index.cjs";
import { addressBook } from "./people.mjs";
import { createHmac, randomUUID, timingSafeEqual } from "node:crypto";
import { existsSync, mkdirSync, realpathSync, rmSync } from "node:fs";
import { resolve, join } from "node:path";
import { DatabaseSync } from "node:sqlite";
import tricore from "../tricore/index.cjs";
import { launchAdapter } from "./transport.mjs";
import { createOutbox } from "./outbox.mjs";
import { createMediaCache } from "./media-cache.mjs";

const { TriCore, openStore } = tricore;
const sources = new Set(["Telegram", "WhatsApp", "MAX"]);
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;
const credentialFiles = [
  "private.sqlite", "private.sqlite-wal", "private.sqlite-shm", "private.sqlite-journal",
  "td", "media", "max.bin", "max.bin.tmp",
];

export async function createHost({ dir, masterKey, pythonPath, allowQueuedSend = false }, launch = launchAdapter) {
  if (!Buffer.isBuffer(masterKey) || masterKey.length !== 32) {
    throw TypeError("masterKey must be a 32-byte Buffer");
  }
  mkdirSync(dir, { recursive: true, mode: 0o700 });
  const root = realpathSync(dir);
  const lock = new DatabaseSync(join(root, "runtime-lock.sqlite"));
  try {
    lock.exec("pragma busy_timeout=0; begin exclusive");
  } catch {
    lock.close();
    throw Error("Runtime directory is already open or unavailable");
  }

  const slots = new Map();
  const key = Buffer.from(masterKey);
  const derive = (scope) => createHmac("sha256", key).update(scope).digest();
  const directory = (id) => join(root, id);
  const purge = (id) => rmSync(directory(id), { recursive: true, force: true });
  const clearCredentials = (id) => {
    for (const name of credentialFiles) {
      rmSync(join(directory(id), name), { recursive: true, force: true });
    }
  };

  function clearHistory(store, source) {
    store.db.exec("pragma secure_delete=on; begin immediate");
    try {
      const tables = store.all(`select name from pragma_table_list
        where schema='main' and type='table' and name not like 'sqlite_%'
        order by name <> 'chats'`);
      for (const { name } of tables) {
        store.db.exec('delete from "' + name.replaceAll('"', '""') + '"');
      }
      store.db.exec("insert into pv_search(pv_search) values('rebuild')");
      store.status(source, "Не подключён");
      store.db.exec("commit");
    } catch (error) {
      store.db.exec("rollback");
      throw error;
    }
    store.db.exec("pragma wal_checkpoint(truncate)");
  }

  let registry, people, devices;
  let queue = Promise.resolve();
  let ending = false;
  let closing;
  const enqueue = (fn) => {
    if (ending) return Promise.reject(Error("Runtime closed"));
    const next = queue.then(fn);
    queue = next.catch(() => {});
    return next;
  };

  function attach(id, source, reset = false) {
    const dir = directory(id);
    const store = openStore("live", false, dir, {key:derive("slot:" + id),migrate:true});
    const core = new TriCore(store);
    const slot = { id, source, core, blocked: false };
    const cacheMedia = createMediaCache(store.db);
    const start = () => {
      if (source === "Telegram") rmSync(join(dir, "media"), { recursive: true, force: true });
      return launch({ source, dir, key: derive("slot:" + id), pythonPath });
    };
    let generation = 0;
    let worker, watchdog, restartAt = 0, failures = 0, healthySince = 0, restarting = false;
    async function supervise() {
      if (ending || slot.blocked || !worker || restarting) return;
      const now = Date.now();
      if (!worker.closed) {
        healthySince ||= now;
        if (now-healthySince > 60000) failures = 0;
        restartAt = 0;
        return;
      }
      clearReady();
      healthySince = 0;
      if (!restartAt) restartAt = now + Math.min(60000,1000 * 2 ** Math.min(failures++,6)) + Math.random()*250;
      if (now < restartAt) return;
      restartAt = 0;
      const current = worker;
      restarting = true;
      try {
        await current.close();
        if (!ending && !slot.blocked && worker === current) worker = start();
      } catch { /* Retry after backoff. Never replay a command. */ }
      finally { restarting = false; }
    }
    let verifiedWorker, verifiedAt = 0, checking = false, monitor;
    const clearReady = () => { verifiedWorker = undefined; verifiedAt = 0; };
    const isReady = () => allowQueuedSend === true && !ending && !slot.blocked &&
      worker && !worker.closed && worker === verifiedWorker && Date.now() - verifiedAt < 2000;
    const verify = async () => {
      if (checking || ending || slot.blocked || !worker || worker.closed) return;
      const current = worker;
      checking = true;
      try {
        const ready = await current.call("isReady");
        if (worker === current && !current.closed && !ending && !slot.blocked && ready === true) {
          verifiedWorker = current;
          verifiedAt = Date.now();
        } else clearReady();
      } catch { clearReady(); }
      finally { checking = false; }
    };
    const startOutbox = () => {
      core.outbox = createOutbox(core, { isReady });
      if (allowQueuedSend === true) {
        monitor = setInterval(verify, 750);
        monitor.unref();
        void verify();
      }
    };
    const stopOutbox = () => {
      clearInterval(monitor);
      clearReady();
      core.outbox?.close();
    };
    const stop = async () => {
      generation++;
      clearReady();
      await worker?.close();
      worker = undefined;
      if (source === "Telegram") rmSync(join(dir, "media"), { recursive: true, force: true });
    };
    const invoke = async (op, ...args) => {
      if (slot.blocked || ending) throw Error("Slot unavailable");
      if (worker?.closed && op === "call" && args[0] === "begin") await stop();
      if (slot.blocked || ending) throw Error("Slot unavailable");
      worker ??= start();
      return worker.call(op, ...args);
    };
    const port = {
      async call(op, fields) {
        if (op === "forget") return enqueue(async () => {
          if (slots.get(id) !== slot) throw Error("Unknown slot");
          registry.prepare("update slots set state='forgetting' where id=?").run(id);
          slot.blocked = true;
          stopOutbox();
          await stop();
          clearCredentials(id);
          clearHistory(store, source);
          registry.prepare("update slots set state='active' where id=?").run(id);
          slot.blocked = false;
          startOutbox();
          return { note: "Сессия удалена локально" };
        });
        return invoke("call", op, fields);
      },
      action(chat, request) {
        const download = () => invoke("action", chat, request);
        if (request.op !== "download") return download();
        const current = generation;
        return cacheMedia(chat, request, download, () => !ending && !slot.blocked && generation === current);
      },
      close: stop,
      ...Object.fromEntries(
        (source === "MAX" ? ["markRead", "send", "command"] : ["markRead", "deleteChat", "send", "command"])
          .map((op) => [op, (...args) => invoke(op, ...args)]),
      ),
    };
    try {
      const vaultFile = join(dir,"private.sqlite");
      if (existsSync(vaultFile)) encrypted(vaultFile,derive("slot:"+id),"vault",true).close();
      enableSearch(store);
      if (reset) clearHistory(store, source);
      core.register(source, port);
      if (source === "WhatsApp") core.cleanupChat = (k) => invoke("dropChat", k).catch(() => {});
      worker = start();
      startOutbox();
      watchdog = setInterval(supervise,500);
      watchdog.unref();
      const closeCore = core.close.bind(core);
      core.close = async () => { clearInterval(watchdog); stopOutbox(); await closeCore(); };
      slots.set(id, slot);
    } catch (error) {
      store.db.close();
      throw error;
    }
  }

  async function release() {
    try {
      const current = [...slots.values()];
      slots.clear();
      const results = await Promise.allSettled(current.map(({ core }) => core.close()));
      const failed = results.find((result) => result.status === "rejected");
      if (failed) throw failed.reason;
    } finally {
      key.fill(0);
      try {
        registry?.close();
      } finally {
        lock.close();
      }
    }
  }

  try {
    const expected = derive("pingvela runtime key check v1");
    registry = encrypted(join(root,"registry.sqlite"),key,"registry",legacy=>{
      const row = legacy.prepare("select value from metadata where name='key'").get();
      if (!row || row.value.length!==expected.length || !timingSafeEqual(row.value,expected))
        throw Error("Invalid runtime master key");
    });
    registry.exec(`
      create table if not exists metadata (name text primary key, value blob not null);
      create table if not exists slots (
        id text primary key, source text not null,
        state text not null check (state in ('active', 'removing', 'forgetting'))
      );
    `);
    const check = derive("pingvela runtime key check v1");
    const saved = registry.prepare("select value from metadata where name='key'").get();
    if (!saved) registry.prepare("insert into metadata values ('key', ?)").run(check);
    else if (saved.value.length !== check.length || !timingSafeEqual(saved.value, check)) {
      throw Error("Invalid runtime master key");
    }
    devices = deviceRegistry(registry);
    people = addressBook(registry);
    for (const { id, source, state } of registry.prepare("select * from slots order by rowid").all()) {
      if (!uuid.test(id) || !sources.has(source)) throw Error("Invalid runtime registry");
      if (state === "removing") {
        purge(id);
        registry.prepare("delete from slots where id=?").run(id);
        continue;
      }
      if (state === "forgetting") clearCredentials(id);
      attach(id, source, state === "forgetting");
      if (state === "forgetting") registry.prepare("update slots set state='active' where id=?").run(id);
    }
  } catch (error) {
    await release();
    throw error;
  }

  return {
    people, devices,
    list() {
      return [...slots.values()].map(({ id, source }) => ({ id, source }));
    },
    create(source) {
      return enqueue(async () => {
        if (!sources.has(source)) throw TypeError("Unknown source");
        const id = randomUUID();
        registry.prepare("insert into slots values (?, ?, 'active')").run(id, source);
        try {
          attach(id, source);
        } catch (error) {
          registry.prepare("update slots set state='removing' where id=?").run(id);
          purge(id);
          registry.prepare("delete from slots where id=?").run(id);
          throw error;
        }
        return { id, source };
      });
    },
    get(id) {
      const slot = slots.get(id);
      return slot?.blocked || ending ? undefined : slot?.core;
    },
    async auth(id, op, fields) {
      const slot = slots.get(id);
      if (!slot) throw Error("Unknown slot");
      return slot.core.auth(slot.source, op, fields);
    },
    remove(id) {
      return enqueue(async () => {
        const slot = slots.get(id);
        if (!slot) return;
        registry.prepare("update slots set state='removing' where id=?").run(id);
        slot.blocked = true;
        await slot.core.close();
        purge(id);
        registry.prepare("delete from slots where id=?").run(id);
        slots.delete(id);
      });
    },
    close() {
      ending = true;
      closing ??= queue.then(release);
      return closing;
    },
  };
}

export async function openRuntime({ dir, masterKey, pythonPath, allowQueuedSend = false } = {}) {
  return createHost({ dir, masterKey, allowQueuedSend, pythonPath: pythonPath && resolve(pythonPath) });
}
