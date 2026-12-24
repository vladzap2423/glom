import { closeSync, linkSync, mkdtempSync, openSync, rmSync, statSync, fstatSync, readSync, writeSync, fsyncSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import encrypted from "../tricore/encrypted.cjs";
import { validateOptions } from "./backup.mjs";

const purpose = "portable-history-with-media-v1";
const schema = `
  create table manifest(version integer, source text, account text, chats integer, messages integer, media integer);
  create table chats(k text primary key,s,a,id,title,n,allowed default 0,gap default 0);
  create table msgs(k,id,t,author,body,primary key(k,id));
  create table details(k text,id text,meta text,primary key(k,id));
  create table reactions(k text,id text,actor text,emoji text,stamp integer,primary key(k,id,actor));
  create table media_cache(chat text,message text,attachment integer,data blob,primary key(chat,message,attachment));
  create table drafts(k text primary key,body text);
`;
const visible = `
  with visible as (
    select k,s,a,id,title,n,gap from chats where s=? and a=?
    union all
    select k,s,a,id,title,n,gap from inactive_max i where s=? and a=?
      and not exists(select 1 from chats c where c.k=i.k)
  )
  select * from visible c where not exists(
    select 1 from removed_chats r where r.k=c.k and r.hidden=1)`;

// Keep the source snapshot stable and copy one attachment at a time.
function copy(from, to, {source, account}, restoring) {
  const heads = restoring ? from.prepare("select k,s,a,id,title,n,gap from chats").iterate()
    : from.prepare(visible).iterate(source,account,source,account);
  const addChat = to.prepare("insert into chats(k,s,a,id,title,n,gap,allowed) values(?,?,?,?,?,?,?,0)");
  const queries = [
    ["msgs", "k,id,t,author,body", "where k=? order by rowid"],
    ["details", "k,id,meta", "where k=? and exists(select 1 from msgs m where m.k=details.k and m.id=details.id)"],
    ["reactions", "k,id,actor,emoji,stamp", "where k=? and exists(select 1 from msgs m where m.k=reactions.k and m.id=reactions.id)"],
    ["drafts", "k,body", "where k=?"],
    ["media_cache", "chat,message,attachment,data", "where chat=? and exists(select 1 from msgs m where m.k=chat and m.id=message)"],
  ].map(([table, fields, clause]) => {
    const names = fields.split(",");
    return { table, names, read: from.prepare(`select ${fields} from ${table} ${clause}`),
      write: to.prepare(`insert into ${table}(${fields}) values(${names.map(()=>"?")})`) };
  });
  const result = {chats:0,messages:0,media:0};
  for (const {k,s,a,id,title,n,gap} of heads) {
    if (s !== source || a !== account || !id || k !== JSON.stringify([source, account, id]))
      throw Error("Archive account mismatch");
    addChat.run(k,s,a,id,title,n,gap);
    result.chats++;
    for (const {table,names,read,write} of queries) {
      for (const row of read.iterate(k)) {
        if (table === "msgs" && !Number.isSafeInteger(row.t)) throw Error("Invalid message timestamp");
        if (write.run(...names.map(name => row[name])).changes !== 1) throw Error("Incomplete backup");
        if (table === "msgs") result.messages++;
        if (table === "media_cache") result.media++;
      }
    }
  }
  if (!result.chats) throw Error("No history for this account");
  return result;
}

function snapshot(from, to, work) {
  from.exec("begin");
  try {
    to.exec("begin immediate");
    try {
      const result = work();
      to.exec("commit");
      return result;
    } catch (error) {
      if (to.inTransaction) to.exec("rollback");
      throw error;
    }
  } finally { from.exec("rollback"); }
}

export function exportHistoryFile(store, file, options) {
  validateOptions(options);
  return publish(file, path => {
    const db = encrypted(path, options.key, purpose, false);
    let result;
    try {
      db.exec("pragma journal_mode=delete; pragma synchronous=full;");
      result = snapshot(store.db, db, () => {
        db.exec(schema);
        const counts = copy(store.db, db, options, false);
        db.prepare("insert into manifest values(1,?,?,?,?,?)").run(
          options.source,options.account,counts.chats,counts.messages,counts.media);
        return counts;
      });
      if (db.pragma("quick_check",{simple:true}) !== "ok") throw Error("Backup integrity failure");
    } finally { db.close(); }
    return result;
  });
}

function publish(file, work) {
  const target = resolve(file);
  const dir = mkdtempSync(join(dirname(target), ".pv-"));
  const path = join(dir, "archive");
  try {
    closeSync(openSync(path, "wx", 0o600));
    const result = work(path);
    linkSync(path, target); // Atomic publication without replacing a previous backup.
    return result;
  } finally { rmSync(dir,{recursive:true,force:true}); }
}

export function restoreHistoryFile(store, file, options) {
  validateOptions(options);
  if (!statSync(file).isFile()) throw Error("Invalid backup file");
  const db = encrypted(resolve(file), options.key, purpose, false, true);
  try {
    return snapshot(db, store.db, () => {
      if (db.pragma("quick_check",{simple:true}) !== "ok") throw Error("Backup integrity failure");
      const manifest = db.prepare("select * from manifest").get();
      if (manifest?.version !== 1 || manifest.source !== options.source || manifest.account !== options.account)
        throw Error("Archive account mismatch");
      for (const table of ["chats","inactive_max","msgs","details","drafts","media_cache","removed_chats","deleted_messages","reactions","read_marks"]) {
        if (store.db.prepare(`select 1 from ${table} limit 1`).get()) throw Error("History destination is in use");
      }
      const result = copy(db, store.db, options, true);
      for (const name of Object.keys(result)) if (result[name] !== manifest[name]) throw Error("Incomplete backup");
      return result;
    });
  } finally { db.close(); }
}

// Protect a pre-existing, closed file without modifying it. No original paths in the archive.
const filePurpose = "portable-opaque-file-v1";
export function protectFile(input, output, key) {
  return publish(output, path => {
    const db = encrypted(path, key, filePurpose, false);
    try {
      const fd = openSync(input,"r");
      const block = Buffer.alloc(1024*1024);
      try {
        const before = fstatSync(fd,{bigint:true});
        if (!before.isFile()) throw Error("Expected a regular file");
        db.exec("pragma synchronous=full; pragma journal_mode=delete");
        db.transaction(() => {
          db.exec("create table chunks(seq integer primary key,data blob); create table manifest(bytes integer)");
          const insert = db.prepare("insert into chunks(data) values(?)");
          let size = 0;
          for (;;) {
            const n = readSync(fd,block,0,block.length,null);
            if (!n) break;
            insert.run(block.subarray(0,n));
            size += n;
          }
          const after = fstatSync(fd,{bigint:true});
          if (before.size !== BigInt(size) || before.mtimeNs !== after.mtimeNs || before.ctimeNs !== after.ctimeNs)
            throw Error("File changed during encryption");
          db.prepare("insert into manifest values(?)").run(size);
        })();
        if (db.pragma("quick_check",{simple:true}) !== "ok") throw Error("File integrity failure");
      } finally { block.fill(0); closeSync(fd); }
    } finally { db.close(); }
  });
}

// Decryption is explicit and always writes a new private file.
export function unprotectFile(input, output, key) {
  const db = encrypted(resolve(input), key, filePurpose, false, true);
  try {
    db.exec("begin");
    if (db.pragma("quick_check",{simple:true}) !== "ok") throw Error("File integrity failure");
    const {bytes} = db.prepare("select bytes from manifest").get();
    publish(output, path => {
      const fd = openSync(path,"w");
      let size = 0, index = 0;
      try {
        for (const {seq,data} of db.prepare("select seq,data from chunks order by seq").iterate()) {
          if (seq !== ++index || !Buffer.isBuffer(data) || data.length > 1024*1024) throw Error("Invalid chunk");
          try {
            for (let offset=0; offset<data.length;) {
              const n = writeSync(fd,data,offset,data.length-offset);
              if (!n) throw Error("Incomplete write");
              offset += n;
            }
            size += data.length;
          } finally { data.fill(0); }
        }
        if (size !== bytes) throw Error("Incomplete file");
        fsyncSync(fd);
      } finally { closeSync(fd); }
    });
  } finally { db.close(); }
}
