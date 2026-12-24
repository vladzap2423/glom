const { DatabaseSync } = require("node:sqlite");
module.exports = function (dir, safe, key) {
  const file = require("path").join(dir,"private.sqlite");
  const db = key ? require("./encrypted.cjs")(file,key,"vault",true) : new DatabaseSync(file);
  db.exec(
    "pragma busy_timeout=3000;create table if not exists secrets(k text primary key,v blob)",
  );
  const get = db.prepare("select v from secrets where k=?"),
    set = db.prepare("insert or replace into secrets values(?,?)"),
    remove = db.prepare("delete from secrets where k=?");
  function allowed(source, k) {
    if (typeof k !== "string") return false;
    if (source === "Telegram") return k === "telegram" || k === "tdkey";
    return (
      (source === "WhatsApp" &&
        (k === "wa" ||
          k === "contacts-loaded-v1" ||
          k.startsWith("[") ||
          k.startsWith("quote:"))) ||
      (source === "WhatsApp" && k.startsWith("media:"))
    );
  }
  return {
    close: () => db.close(),
    dropChat(k) {
      if (JSON.parse(k)[0] !== "WhatsApp") return;
      const prefix = JSON.stringify([k]).slice(0, -1) + ",";
      db.prepare(
        "delete from secrets where substr(k,1,6) in ('media:','quote:') and substr(k,7,length(?))=?",
      ).run(prefix, prefix);
    },
    run(source, op, args) {
      if (op === "clear" && source === "WhatsApp") {
        db.exec("delete from secrets where substr(k,1,1)='['");
        return true;
      }
      if (op === "read" && allowed(source, args)) {
        const row = get.get(args);
        return row ? safe.decryptString(Buffer.from(row.v)) : null;
      }
      if (op !== "write" || !Array.isArray(args)) throw Error();
      db.exec("begin immediate");
      try {
        for (const [k, v] of args) {
          if (!allowed(source, k)) throw Error();
          if (v === null) remove.run(k);
          else set.run(k, safe.encryptString(v));
        }
        db.exec("commit");
        return true;
      } catch {
        db.exec("rollback");
        throw Error("Vault write failed");
      }
    },
  };
};
