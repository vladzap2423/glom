import { createCipheriv, createDecipheriv, randomBytes } from "node:crypto";

const header = Buffer.from("GlomHistory\x01");
const nonceSize = 12;
const tagSize = 16;
const legacyHeader = Buffer.from("PingVelaHistory\x01");
const maxBytes = 128 * 1024 * 1024;
const sources = new Set(["Telegram", "WhatsApp", "MAX"]);

export function validateOptions({ source, account, key }) {
  if (!sources.has(source) || typeof account !== "string" || !account ||
      account.length > 256 || !Buffer.isBuffer(key) || key.length !== 32)
    throw new TypeError("Invalid history archive options");
}

function transaction(db, work, start = "begin") {
  db.exec(start);
  try {
    const result = work();
    db.exec("commit");
    return result;
  } catch (error) {
    db.exec("rollback");
    throw error;
  }
}

function collect(store, source, account) {
  const { db } = store;
  return transaction(db, () => {
    const chats = db.prepare(`
      with accounts as (
        select k,id,title,n,gap from chats where s=? and a=?
        union all
        select k,id,title,n,gap from inactive_max i where s=? and a=?
          and not exists(select 1 from chats c where c.k=i.k)
      )
      select k,id,title,n,gap from accounts c
      where not exists(select 1 from removed_chats r where r.k=c.k and r.hidden=1)
      order by k
    `).all(source, account, source, account);
    if (!chats.length) throw Error("No history for this account");

    const messages = db.prepare(`
      select m.id,m.t,m.author,m.body,d.meta
      from msgs m left join details d on d.k=m.k and d.id=m.id
      where m.k=? order by m.t,m.rowid
    `);
    const reactions = db.prepare(`
      select r.id,r.actor,r.emoji,r.stamp
      from reactions r join msgs m on m.k=r.k and m.id=r.id
      where r.k=? order by r.id,r.actor
    `);
    return {
      source,
      account,
      chats: chats.map(({ k, id, title, n, gap }) => {
        if (k !== JSON.stringify([source, account, id])) throw Error("Invalid chat scope");
        return { id, title, n, gap, messages: messages.all(k), reactions: reactions.all(k) };
      }),
    };
  });
}

export function exportHistory(store, { source, account, key }) {
  validateOptions({ source, account, key });
  const plaintext = Buffer.from(JSON.stringify(collect(store, source, account)));
  try {
    if (plaintext.length > maxBytes) throw Error("History archive exceeds the size limit");
    const nonce = randomBytes(nonceSize);
    const cipher = createCipheriv("aes-256-gcm", key, nonce).setAAD(header);
    const ciphertext = Buffer.concat([cipher.update(plaintext), cipher.final()]);
    return Buffer.concat([header, nonce, cipher.getAuthTag(), ciphertext]);
  } finally {
    plaintext.fill(0);
  }
}

function open(archive, key) {
  const magic = Buffer.isBuffer(archive) && archive.subarray(0, legacyHeader.length).equals(legacyHeader)
    ? legacyHeader : header;
  const overhead = magic.length + nonceSize + tagSize;
  if (!Buffer.isBuffer(archive) || archive.length <= overhead ||
      archive.length > maxBytes + overhead || !archive.subarray(0, magic.length).equals(magic))
    throw Error("Invalid history archive");
  const nonceEnd = magic.length + nonceSize;
  const decipher = createDecipheriv("aes-256-gcm", key, archive.subarray(magic.length, nonceEnd))
    .setAAD(magic)
    .setAuthTag(archive.subarray(nonceEnd, overhead));
  const pending = decipher.update(archive.subarray(overhead));
  try {
    // Authenticate before parsing or changing the destination.
    const final = decipher.final();
    return JSON.parse(final.length ? Buffer.concat([pending, final]).toString("utf8") : pending.toString("utf8"));
  } catch {
    throw Error("History archive authentication or decoding failed");
  } finally {
    pending.fill(0);
  }
}

function string(value, label) {
  if (typeof value !== "string") throw Error("Invalid archive " + label);
  return value;
}

function integer(value, label) {
  if (!Number.isSafeInteger(value)) throw Error("Invalid archive " + label);
  return value;
}

export function restoreHistory(store, archive, { source, account, key }) {
  validateOptions({ source, account, key });
  const data = open(archive, key);
  if (data?.source !== source || data.account !== account ||
      !Array.isArray(data.chats) || !data.chats.length)
    throw Error("History archive account mismatch");

  const { db } = store;
  return transaction(db, () => {
    if (db.prepare(`
      select 1 from chats union all select 1 from inactive_max
      union all select 1 from msgs union all select 1 from deleted_messages
      union all select 1 from removed_chats limit 1
    `).get()) throw Error("History destination is in use");

    const addChat = db.prepare("insert into chats(k,s,a,id,title,n,allowed,gap) values(?,?,?,?,?,?,0,?)");
    const addMessage = db.prepare("insert into msgs(k,id,t,author,body) values(?,?,?,?,?)");
    const addDetails = db.prepare("insert into details(k,id,meta) values(?,?,?)");
    const addReaction = db.prepare("insert into reactions(k,id,actor,emoji,stamp) values(?,?,?,?,?)");
    let messages = 0;
    for (const chat of data.chats) {
      const id = string(chat.id, "chat ID");
      const k = JSON.stringify([source, account, id]);
      const n = chat.n === null ? null : integer(chat.n, "unread count");
      if (!id || !Array.isArray(chat.messages) || !Array.isArray(chat.reactions) ||
          (chat.gap !== 0 && chat.gap !== 1))
        throw Error("Invalid archive chat");
      addChat.run(k, source, account, id, string(chat.title, "title"), n, chat.gap);
      const ids = new Set();
      for (const m of chat.messages) {
        const mid = string(m.id, "message ID");
        if (!mid) throw Error("Invalid archive message");
        addMessage.run(k, mid, integer(m.t, "timestamp"),
          string(m.author, "author"), string(m.body, "body"));
        if (m.meta !== null) addDetails.run(k, mid, string(m.meta, "details"));
        ids.add(mid);
        messages++;
      }
      for (const r of chat.reactions) {
        if (!ids.has(r.id)) throw Error("Invalid archive reaction");
        addReaction.run(k, r.id, string(r.actor, "reaction actor"),
          string(r.emoji, "reaction text"), integer(r.stamp, "reaction time"));
      }
    }
    return { chats: data.chats.length, messages };
  }, "begin immediate");
}
