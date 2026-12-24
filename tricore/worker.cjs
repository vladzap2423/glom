const port = process.parentPort;
const pending = new Map();
let seq = 0,
  adapter,
  store;
function remote(op, args) {
  return new Promise((resolve, reject) => {
    const id = ++seq;
    const timer = setTimeout(() => {
      pending.delete(id);
      reject(Error("Timeout"));
    }, 30000);
    pending.set(id, (x) => {
      clearTimeout(timer);
      x.failed ? reject(Error("Host unavailable")) : resolve(x.result);
    });
    port.postMessage({ kind: "service", id, op, args });
  });
}
port.on("message", async ({ data: x }) => {
  if (x.kind === "result") {
    pending.get(x.id)?.(x);
    pending.delete(x.id);
    return;
  }
  try {
    let result;
    switch (x.op) {
      case "init": {
        const { source, dir, root } = x.args;
        store = require("./store.cjs")("live", false, root, {key: Buffer.from(x.args.key)});
        if (source === "Telegram") {
          const t = require("tdl");
          t.configure({
            tdjson: require("prebuilt-tdlib").getTdjson(),
            verbosityLevel: 0,
          });
          if (!t.execute({ _: "getOption", name: "version" }).value)
            throw Error();
        } else if (source === "WhatsApp") {
          await import("../vendor/baileys/lib/index.js");
        } else throw Error();
        const factory =
          source === "Telegram"
            ? require("./adapters/telegram.cjs")
            : require("./adapters/whatsapp.cjs");
        adapter = factory(store, dir, remote);
        await adapter.init();
        result = true;
        break;
      }
      case "call":
        result = await adapter.call(...x.args);
        break;
      case "markRead":
      case "deleteChat":
      case "send":
      case "action":
        if (Date.now() > x.deadline) throw Error();
        result = await adapter[x.op](...x.args);
        break;
      case "close":
        await adapter?.close();
        store?.db.close();
        result = true;
        break;
      default:
        throw Error();
    }
    port.postMessage({ id: x.id, result });
  } catch {
    port.postMessage({ id: x.id, failed: true });
  }
});
port.on("close", () => process.exit(0));

