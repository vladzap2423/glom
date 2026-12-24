const path = require("node:path");
const crypto = require("node:crypto");
const openStore = require("../tricore/store.cjs");
const openVault = require("../tricore/vault.cjs");

function encryption(key) {
  return {
    encryptString(value) {
      const nonce = crypto.randomBytes(12);
      const cipher = crypto.createCipheriv("aes-256-gcm", key, nonce);
      const body = Buffer.concat([cipher.update(value, "utf8"), cipher.final()]);
      return Buffer.concat([nonce, cipher.getAuthTag(), body]);
    },
    decryptString(value) {
      const decipher = crypto.createDecipheriv("aes-256-gcm", key, value.subarray(0, 12));
      decipher.setAuthTag(value.subarray(12, 28));
      return Buffer.concat([decipher.update(value.subarray(28)), decipher.final()]).toString("utf8");
    },
  };
}

let store, vault, adapter, closing, provider;
async function initialize({ source, dir, key, pythonPath }) {
  provider = source;
  const processes = {
    Telegram: "telegram",
    WhatsApp: "whatsapp",
    MAX: "max",
  };
  if (source === "Telegram") {
    const tdl = require("tdl");
    tdl.configure({ tdjson: require("prebuilt-tdlib").getTdjson(), verbosityLevel: 0 });
  }
  store = openStore("live", false, dir, {key});
  const safe = encryption(key);
  vault = openVault(dir, safe, key);
  const remote = async (op, args) => {
    if (closing) throw Error("Adapter closed");
    if (op === "proxy") return null;
    if (source === "WhatsApp" && op === "write") {
      args = args.filter(([key, value]) => {
        if (value === null || (!key.startsWith("media:") && !key.startsWith("quote:"))) return true;
        const [chat, id] = JSON.parse(key.slice(6));
        return store.all("select 1 from msgs where k=? and id=?", chat, id).length > 0;
      });
    }
    return vault.run(source, op, args);
  };
  const factory = require(path.join(__dirname, "../tricore/adapters", processes[source] + ".cjs"));
  adapter = factory(store, dir, source === "MAX" ? safe : remote, pythonPath);
  await adapter.init?.();
}

function shutdown() {
  closing ??= (async () => {
    try {
      await adapter?.close();
    } finally {
      if (provider === "MAX") {
        vault?.close();
        store?.db.close();
        if (process.connected) process.disconnect();
      } else process.exit(0);
    }
  })();
  return closing;
}

process.on("disconnect", shutdown);
process.on("SIGTERM", shutdown);
process.on("message", async ({ id, op, args, deadline }) => {
  if (op === "close") return shutdown();
  let response = { id };
  try {
    if (closing || Date.now() > deadline) throw Error("Adapter unavailable");
    if (op === "init") await initialize(args[0]);
    else if (op === "dropChat") vault.dropChat(args[0]);
    else response.result = await adapter[op](...args);
  } catch {
    response.failed = true;
  }
  if (process.connected) process.send(response, () => {});
});
