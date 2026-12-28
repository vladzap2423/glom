const fs = require("node:fs");
const path = require("node:path");
const crypto = require("node:crypto");

module.exports = function profileKey(root, storage) {
  if (!storage.isEncryptionAvailable() || storage.getSelectedStorageBackend?.()==="basic_text")
    throw Error("OS key storage unavailable");
  fs.mkdirSync(root,{recursive:true, mode:0o700});
  const legacy=path.join(root,"pingvela-history.keychain");
  const file=fs.existsSync(legacy) ? legacy : path.join(root,"glom-history.keychain");
  if (!fs.existsSync(file)) {
    const db=path.join(root,"live.sqlite");
    if (fs.existsSync(db) && fs.statSync(db).size) {
      const header=Buffer.alloc(16), fd=fs.openSync(db,"r");
      try {fs.readSync(fd,header,0,16,0);} finally {fs.closeSync(fd);}
      if (!header.equals(Buffer.from("SQLite format 3\0"))) throw Error("Missing history key");
    }
    const wrapped=storage.encryptString(crypto.randomBytes(32).toString("hex"));
    fs.writeFileSync(file,wrapped,{flag:"wx",mode:0o600,flush:true});
  }
  const hex=storage.decryptString(fs.readFileSync(file));
  if (!/^[a-f0-9]{64}$/.test(hex)) throw Error("Invalid history key");
  return Buffer.from(hex,"hex");
};
