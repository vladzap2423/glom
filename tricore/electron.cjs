const { utilityProcess, session, safeStorage } = require("electron");
const path = require("path");
const { TriCore, openStore } = require("./index.cjs");
function isolated(source, store, dir, root, vault, key) {
  const pending = new Map();
  let seq = 0,
    child,
    ready,
    closed = false,
    retries = 0,
    restart;
  async function service(op, args) {
    if (source === "WhatsApp" && op === "write")
      args = args.filter(([key]) => {
        if (!key.startsWith("media:") && !key.startsWith("quote:")) return true;
        const [k, id] = JSON.parse(key.slice(6));
        return (
          store.all("select 1 from msgs where k=? and id=?", k, id).length > 0
        );
      });
    if (op !== "proxy") return vault.run(source, op, args);
    const url =
      source === "Telegram"
        ? "https://my.telegram.org"
        : "https://web.whatsapp.com";
    const rule = (await session.defaultSession.resolveProxy(url))
      .split(";")[0]
      .trim();
    if (rule === "DIRECT") return null;
    const match = /^PROXY ([\w.-]+):(\d+)$/i.exec(rule);
    if (!match) throw Error();
    return { server: match[1], port: Number(match[2]) };
  }
  function rpc(op, args, ms = 30000) {
    const proc = child;
    return new Promise((resolve, reject) => {
      if (!proc || pending.size >= 32) throw Error("Unavailable");
      const id = ++seq;
      const timeout = setTimeout(() => {
        pending.delete(id);
        reject(Error("Timeout"));
        if (child === proc) proc.kill();
      }, ms);
      pending.set(id, (x) => {
        clearTimeout(timeout);
        pending.delete(id);
        x.failed ? reject(Error("Adapter unavailable")) : resolve(x.result);
      });
      try {
        proc.postMessage({ id, op, args, deadline: Date.now() + ms });
      } catch {
        pending.get(id)({ failed: true });
      }
    });
  }
  function launch() {
    if (closed || child) return;
    clearTimeout(restart);
    const proc = (child = utilityProcess.fork(
      path.join(__dirname, "worker.cjs"),
      [],
      { serviceName: "TriCore " + source, stdio: "ignore" },
    ));
    proc.on("message", async (x) => {
      if (proc !== child) return;
      if (x.kind !== "service") {
        pending.get(x.id)?.(x);
        return;
      }
      let response = { kind: "result", id: x.id };
      try {
        response.result = await service(x.op, x.args);
      } catch {
        response.failed = true;
      }
      if (child === proc)
        try {
          proc.postMessage(response);
        } catch {}
    });
    proc.once("exit", () => {
      if (proc !== child) return;
      child = null;
      for (const done of pending.values()) done({ failed: true });
      if (!closed) {
        store.status(source, "Процесс остановлен");
        if (retries < 3) restart = setTimeout(launch, 1000 * 2 ** retries++);
      }
    });
    ready = rpc("init", { source, dir, root, key }).catch(() => {
      if (child === proc && !closed) {
        store.status(source, "Ошибка запуска");
        proc.kill();
      }
      return false;
    });
  }
  launch();
  return {
    async call(op, p) {
      if (!child && op === "begin") {
        retries = 0;
        launch();
      }
      if (!(await ready)) throw Error();
      return rpc("call", [op, p]);
    },
    async markRead(c) {
      if (!(await ready)) throw Error();
      return rpc("markRead", [c]);
    },
    async deleteChat(c) {
      if (!(await ready)) throw Error();
      return rpc("deleteChat", [c]);
    },
    async send(c, body) {
      if (!(await ready)) throw Error();
      return rpc("send", [c, body]);
    },
    async action(c, p) {
      if (!(await ready)) throw Error();
      return rpc("action", [c, p], 90000);
    },
    async close() {
      closed = true;
      clearTimeout(restart);
      const proc = child;
      if (proc) {
        try {
          await rpc("close", [], 2500);
        } finally {
          proc.kill();
        }
      }
    },
  };
}
module.exports = function create(mode, dir, root) {
  const key = mode === "live" ? require("./electron-key.cjs")(root, safeStorage) : undefined;
  const d = openStore(mode, false, root, key && {key, migrate:true});
  const core = new TriCore(d, { readOnly: mode === "demo" });
  if (mode === "demo") return core;
  const vault = require("./vault.cjs")(dir, safeStorage, key);
  core.register("WhatsApp", isolated("WhatsApp", d, dir, root, vault, key));
  d.db.exec(
    "create table if not exists web_profile(id text primary key, connected integer)",
  );
  let native;
  const getNative = () =>
    (native ||= isolated("Telegram", d, dir, root, vault, key));
  if (!d.all("select 1 from web_profile").length || vault.run("Telegram","read","telegram")) getNative();
  core.register(
    "Telegram",
    require("./adapters/telegram-web.cjs")(d, {
      ...Object.fromEntries(
        ["call", "action", "send", "markRead", "deleteChat"].map((op) => [
          op,
          (...args) => getNative()[op](...args),
        ]),
      ),
      async close() {
        await native?.close();
      },
      hasKeys() {
        return !!vault.run("Telegram", "read", "telegram");
      },
    }),
  );
  core.register("MAX", require("./adapters/max.cjs")(d, dir, safeStorage));
  core.cleanupChat = (k) => vault.dropChat(k);
  const close = core.close.bind(core);
  core.close = async () => {
    await close();
    vault.close();
    key.fill(0);
  };
  return core;
};
