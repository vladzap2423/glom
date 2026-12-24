const fs = require("node:fs");
const {createHmac} = require("node:crypto");
const DB = require("better-sqlite3-multiple-ciphers");

function plaintext(path) {
  if (!fs.existsSync(path)) return false;
  const fd = fs.openSync(path, "r");
  try {
    const header = Buffer.alloc(16);
    return fs.readSync(fd, header, 0, 16, 0) === 16 && header.equals(Buffer.from("SQLite format 3\0"));
  } finally { fs.closeSync(fd); }
}

function configure(db) {
  db.pragma("cipher='sqlcipher'");
  db.pragma("legacy=4");
  if (db.pragma("cipher",{simple:true}) !== "sqlcipher") throw Error("SQLCipher unavailable");
  db.pragma("temp_store=MEMORY");
}

// Only the process holding the runtime directory lock may migrate old stores.
// Verify the old registry HMAC before changing even one page.
module.exports = function encrypted(path, parent, purpose, migrate, readonly=false) {
  if (!Buffer.isBuffer(parent) || parent.length!==32) throw TypeError("Invalid database key");
  const key = createHmac("sha256",parent).update("pingvela:db:v1:"+purpose).digest();
  let db;
  try {
    if (plaintext(path)) {
      if (readonly || !migrate) throw Error("Unencrypted profile refused");
      db = new DB(path,{fileMustExist:true});
      configure(db);
      if (typeof migrate==="function") migrate(db);
      if (db.pragma("quick_check",{simple:true})!=="ok") throw Error("Corrupt source database");
      if (db.pragma("journal_mode=DELETE",{simple:true})!=="delete") throw Error("Database in use");
      db.pragma("synchronous=FULL");
      db.rekey(key);
      db.close();
      if (plaintext(path)) throw Error("Database encryption failed");
    }
    db = new DB(path,{readonly});
    configure(db);
    db.key(key);
    db.prepare("select count(*) from sqlite_schema").get();
    db.pragma("secure_delete=ON");
    Object.defineProperty(db,"isTransaction",{get(){return db.inTransaction;}});
    Object.defineProperty(db,"isOpen",{get(){return db.open;}});
    Object.defineProperty(db,"isReadOnly",{get(){return db.readonly;}});
    return db;
  } catch (e) {
    if (db?.open) db.close();
    if (e.code==="SQLITE_NOTADB") throw Error("Invalid runtime master key or corrupt database");
    throw e;
  } finally { key.fill(0); }
};
