const { DatabaseSync } = require("node:sqlite");
const fs = require("node:fs"),
  path = require("node:path"),
  crypto = require("node:crypto");
function inspect(file) {
  const db = new DatabaseSync(file, { readOnly: true });
  try {
    if (db.prepare("pragma quick_check").get().quick_check !== "ok")
      throw Error("Integrity check failed");
    for (const table of ["chats", "msgs", "status"])
      db.prepare("select * from " + table + " limit 0").all();
    return db.prepare("select count(*) messages from msgs").get().messages;
  } finally {
    db.close();
  }
}
function backup(store, dir) {
  if (store.encrypted) throw Error("Use exportHistory with an independent archive key");
  fs.mkdirSync(dir, { recursive: true });
  const file = path.join(
    dir,
    store.mode + "-" + Date.now() + "-" + crypto.randomUUID() + ".sqlite",
  );
  store.db.prepare("VACUUM INTO ?").run(file);
  return { file, messages: inspect(file) };
}
function restore(file, dir, mode) {
  if (
    !["demo", "live"].includes(mode) ||
    !path.basename(file).startsWith(mode + "-")
  )
    throw Error("Wrong backup mode");
  const messages = inspect(file);
  fs.mkdirSync(dir, { recursive: true });
  const out = path.join(dir, mode + ".sqlite");
  if (["", "-wal", "-shm", "-journal"].some((s) => fs.existsSync(out + s)))
    throw Error("Destination in use");
  fs.copyFileSync(file, out, fs.constants.COPYFILE_EXCL);
  const db = new DatabaseSync(out);
  try {
    if (
      db.prepare("select 1 from sqlite_master where name='inactive_max'").get()
    )
      db.exec("update inactive_max set allowed=0");
    for (const trigger of [
      "revoke_bot",
      "bot_new_chat",
      "bot_exclude_removed",
      "bot_returning",
    ])
      db.exec("drop trigger if exists " + trigger);
    for (const table of [
      "bot_grants",
      "bot_globals",
      "bot_overrides",
      "bot_clients",
      "bot_sends",
      "bot_initialized",
    ]) {
      if (db.prepare("select 1 from sqlite_master where name=?").get(table))
        db.exec("drop table " + table);
    }
    db.exec(
      "begin; update chats set allowed=0;update status set label='Архив';commit",
    );
  } finally {
    db.close();
  }
  return { file: out, messages };
}
module.exports = { backup, restore, inspect };
