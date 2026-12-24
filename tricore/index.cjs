const openStore = require("./store.cjs");
const limit = (n = 60) => {
  if (!Number.isInteger(n) || n < 1 || n > 250) throw RangeError("limit");
  return n;
};
const text = (x) => {
  if (typeof x !== "string" || !x.trim())
    throw TypeError("Expected non-empty string");
  return x;
};
const keyOf = (source, account, chat) =>
  JSON.stringify([source, account, chat].map(text));
class TriCore {
  #ports = new Map();
  #pending = new Set();
  #closed = false;
  constructor(store, { readOnly = false } = {}) {
    this.store = store;
    this.readOnly = readOnly || store.mode === "demo" || !!store.db.isReadOnly;
    store.db.function("tri_fold", { deterministic: true }, (s) =>
      String(s ?? "").toLowerCase(),
    );
  }
  register(source, port) {
    text(source);
    if (
      this.#closed ||
      this.#ports.has(source) ||
      typeof port?.call !== "function" ||
      typeof port.close !== "function"
    )
      throw Error("Invalid adapter");
    this.#ports.set(source, port);
    return this;
  }
  sources() {
    return [...this.#ports].map(([source, p]) => ({
      source,
      send: !this.readOnly && typeof p.send === "function",
    }));
  }
  #port(s) {
    const p = this.#ports.get(s);
    if (!p || this.#closed) throw Error("Unavailable source");
    return p;
  }
  async auth(source, op = "begin", fields = {}) {
    if (!["begin", "answer", "poll", "forget"].includes(op))
      throw Error("Invalid operation");
    return {
      ...(await this.#port(source).call(op, { ...fields, source })),
      source,
    };
  }
  status() {
    return this.store.all("select * from status order by s");
  }
  chats({
    source = null,
    unread = false,
    onlyKey = null,
    query = "",
    take = 100,
    offset = 0,
  } = {}) {
    if (!Number.isSafeInteger(offset) || offset < 0) throw RangeError("offset");
    const q = query.trim().toLowerCase();
    return this.store.all(
      `select c.*,l.name nickname,m.id lastId,case when w.stamp>coalesce(m.t,0) then w.stamp else m.t end lastTime,
 case when w.k is not null then coalesce(nullif(w.preview,''),substr(m.body,1,180)) else substr(m.body,1,180) end preview from chats c left join web_previews w on w.k=c.k left join local_names l on l.k=c.k
 left join msgs m on m.rowid=(select rowid from msgs where k=c.k order by t desc,rowid desc limit 1)
 where not exists(select 1 from removed_chats r where r.k=c.k and r.hidden=1) and (? is null or c.k=?) and (? is null or c.s=?) and (?=0 or c.n>0)
 and (?='' or instr(tri_fold(c.title),?) or instr(tri_fold(coalesce(l.name,'')),?) or exists(select 1 from msgs h where h.k=c.k and instr(tri_fold(h.body),?)))
 order by lastTime desc,c.k limit ? offset ?`,
      onlyKey,
      onlyKey,
      source,
      source,
      +!!unread,
      q,
      q,
      q,
      q,
      limit(take),
      offset,
    );
  }
  messages(k, { before = null, take = 60, query = "", fileKind = null } = {}) {
    text(k);
    const q = query.trim().toLowerCase();
    let args = [k];
    let cursor = "";
    if (before) {
      if (!Number.isSafeInteger(before.t) || !Number.isSafeInteger(before.row))
        throw RangeError("cursor");
      cursor = " and (t,rowid)<(?,?)";
      args.push(before.t, before.row);
    }
    return this.store
      .all(
        "select rowid as row,*,(select meta from details d where d.k=msgs.k and d.id=msgs.id) as meta from msgs where k=? and exists(select 1 from chats c where c.k=msgs.k)" +
          cursor +
          (fileKind ? " and exists(select 1 from details d,json_each(d.meta,'$.files') f where d.k=msgs.k and d.id=msgs.id and (?='any' or json_extract(f.value,'$.kind')=?))" : "") +
          " and (?='' or instr(tri_fold(body),?)) order by t desc,rowid desc limit ?",
        ...args,
        ...(fileKind ? [fileKind,fileKind] : []),
        q,
        q,
        limit(take),
      )
      .map(({ meta, ...m }) => {
        const info = meta
          ? JSON.parse(meta)
          : { files: [], reply: null, reactions: [] };
        const extra = this.store.all(
          "select emoji,count(*) count from reactions where k=? and id=? and emoji<>'' group by emoji limit 32",
          k,
          m.id,
        );
        if (extra.length) info.reactions = extra;
        if (info.reply)
          info.quote = this.store.all(
            "select substr(body,1,200) body,author from msgs where k=? and id=?",
            k,
            info.reply,
          )[0];
        return { ...m, ...info };
      });
  }
  diagnostics() {
    return this.store.all(
      "select s.s source,s.label,s.t lastSuccess,count(c.k) chats,coalesce(sum(c.gap),0) gaps,coalesce(sum((select count(*) from msgs where k=c.k)),0) messages from status s left join chats c on c.s=s.s group by s.s order by s.s",
    );
  }
  backup(dir) {
    return require("./snapshot.cjs").backup(this.store, dir);
  }
  async action(op, { k, id, index = 0, emoji, file, caption = "", reply, kind, duration }) {
    if (
      !["download", "react", "upload", "avatar"].includes(op) ||
      this.readOnly
    )
      throw Error("Operation unavailable");
    const c = this.store.all(
      "select k,s,a,id from chats where k=?",
      text(k),
    )[0];
    if (!c || keyOf(c.s, c.a, c.id) !== k) throw Error("Unknown chat");
    const target = op === "upload" ? reply : op === "avatar" ? null : text(id);
    if (
      target != null &&
      !this.store.all("select 1 from msgs where k=? and id=?", k, target).length
    )
      throw Error("Unknown message");
    if (op === "react" && !["👍", "❤️", "😂", "🔥", "👏", "😢"].includes(emoji))
      throw Error("Invalid reaction");
    if (
      op === "download" &&
      (!Number.isSafeInteger(index) ||
        index < (c.s === "MAX" ? -20 : 0) ||
        index >= 20)
    )
      throw Error("Invalid index");
    if (
      op === "upload" &&
      (!file ||
        !require("node:path").isAbsolute(file) ||
        typeof caption !== "string" ||
        caption.length > 1024 ||
        require("node:fs").statSync(file).size >
          require("./content.cjs").maxBytes)
    )
      throw Error("Invalid upload");
    const port = this.#port(c.s);
    if (typeof port.action !== "function") throw Error("Unsupported");
    const writing = op === "react" || op === "upload";
    if (writing && this.#pending.has(k)) throw Error("Busy");
    if (writing) this.#pending.add(k);
    try {
      return await port.action(c, {
        op,
        id: target,
        index,
        emoji,
        file: op === "upload" ? file : undefined,
        ...(op === "upload" ? require("./media.cjs").media(file, kind, duration) : {}),
        caption,
      });
    } finally {
      if (writing) this.#pending.delete(k);
    }
  }
  search(query, { take = 50 } = {}) {
    const q = text(query).trim().toLowerCase();
    const indexed = /^[а-яёa-z0-9 ]{3,256}$/u.test(q) &&
      this.store.all("select 1 from sqlite_schema where name='pv_search'").length;
    return this.store.all(
      "select c.s,c.a,c.title,m.* from msgs m join chats c using(k) where " +
        (indexed ? "m.rowid in (select rowid from pv_search where pv_search match ?) and " : "") +
        "instr(tri_fold(m.body),?) order by m.t desc,m.rowid desc limit ?",
      ...(indexed ? ['"' + q + '"'] : []),
      q,
      limit(take),
    );
  }
  async manage(op, { k, lastId, remote = false }) {
    if (
      this.readOnly ||
      typeof remote !== "boolean" ||
      !["markRead", "deleteChat"].includes(op) ||
      this.#pending.has(k)
    )
      throw Error("Unavailable");
    const d = this.store;
    const snapshot = () =>
      d.all(
        "select c.k,c.a,c.s,c.id,c.n,m.id lastId,m.t from chats c left join msgs m on m.rowid=(select rowid from msgs where k=c.k order by t desc,rowid desc limit 1) where c.k=? and not exists(select 1 from removed_chats where k=c.k and hidden=1)",
        text(k),
      )[0];
    const c = snapshot();
    if (!c || keyOf(c.s, c.a, c.id) !== k || c.lastId !== lastId)
      throw Error("Changed chat");
    this.#pending.add(k);
    const cutoff = Math.max(Date.now(), c.t || 0);
    try {
      if (remote) {
        const port = this.#port(c.s);
        if (typeof port[op] !== "function") throw Error("Unsupported");
        await port[op](c);
      }
      d.db.exec("begin immediate");
      try {
        const now = snapshot();
        if (!now || now.lastId !== lastId) throw Error("Changed chat");
        if (op === "markRead") {
          d.run("insert or replace into read_marks values(?,?)", k, c.t || 0);
          d.run("update chats set n=0 where k=?", k);
        } else {
          d.run(
            "insert or replace into removed_chats values(?,?,1)",
            k,
            cutoff,
          );
          for (const table of [
            "web_previews",
            "compositions",
            "drafts",
            "local_names",
            "read_marks",
            "details",
            "reactions",
            "checkpoints",
            "max_progress",
            "msgs",
            "chats",
          ]) {
            if (
              d.all(
                "select 1 from sqlite_master where type='table' and name=?",
                table,
              ).length
            )
              d.run("delete from " + table + " where k=?", k);
          }
        }
        d.db.exec("commit");
      } catch (e) {
        if (d.db.isTransaction) d.db.exec("rollback");
        throw e;
      }
      return { ok: true };
    } finally {
      this.#pending.delete(k);
    }
  }
  allow(k, value) {
    if (
      typeof value !== "boolean" ||
      this.store.run("update chats set allowed=? where k=?", +value, text(k))
        .changes !== 1
    )
      throw Error("Invalid grant");
  }
  capabilities(k) {
    const chat = this.chats({ onlyKey: text(k), take: 1 })[0];
    if (!chat || chat.k !== k || keyOf(chat.s,chat.a,chat.id) !== k)
      throw Error("Unknown chat");
    return !this.readOnly && typeof this.#ports.get(chat.s)?.command === "function"
      ? require("./adapters/commands.cjs").capabilities(chat.s) : [];
  }
  async command(k, request) {
    const { op, id } = request;
    if (!this.capabilities(k).includes(op)) throw Error("Unsupported");
    const ref = (key) => {
      const c = this.chats({ onlyKey: text(key), take: 1 })[0];
      if (!c || keyOf(c.s,c.a,c.id) !== key) throw Error("Unknown chat");
      return { k: key, s: c.s, a: c.a, id: c.id };
    };
    const c = ref(k);
    const payload = { ...request };
    if (["edit","deleteMessage","pin","forward"].includes(op) &&
        !this.store.all("select 1 from msgs where k=? and id=?", k, text(id)).length)
      throw Error("Unknown message");
    if (op === "edit" && text(request.text).length > 4000) throw Error("Invalid edit");
    if (op === "sendLocation" && !(Number.isFinite(request.latitude) && Math.abs(request.latitude)<=90 &&
        Number.isFinite(request.longitude) && Math.abs(request.longitude)<=180)) throw Error("Invalid location");
    if (op === "sendContact" && (text(request.name).length > 128 ||
        !/^\+?[0-9]{3,15}$/.test(text(request.phone)))) throw Error("Invalid contact");
    const keys = new Set([k]);
    if (op === "forward") {
      payload.to = ref(request.to);
      if (payload.to.s !== c.s || payload.to.a !== c.a) throw Error("Invalid destination");
      keys.add(request.to);
    }
    for (const key of keys) if (this.#pending.has(key)) throw Error("Busy");
    for (const key of keys) this.#pending.add(key);
    try {
      return await this.#port(c.s).command(c, payload);
    } finally {
      for (const key of keys) this.#pending.delete(key);
    }
  }
  async send({ k, text: body, reply }) {
    if (this.readOnly || this.#pending.has(k) || text(body).length > 4000)
      throw Error("Send unavailable");
    const c = this.store.all("select * from chats where k=?", text(k))[0];
    if (!c || keyOf(c.s, c.a, c.id) !== k) throw Error("Unknown chat");
    const payload = { text: body.trim() };
    if (reply != null) {
      if (
        !this.store.all("select 1 from msgs where k=? and id=?", k, text(reply))
          .length
      )
        throw Error("Invalid reply");
      payload.replyToMessageID = reply;
    }
    const port = this.#port(c.s);
    this.#pending.add(k);
    try {
      return await port.send({ k, s: c.s, a: c.a, id: c.id }, payload);
    } finally {
      this.#pending.delete(k);
    }
  }
  async close() {
    if (this.#closed) return;
    this.#closed = true;
    await Promise.allSettled(
      [...this.#ports.values()].map(async (p) => p.close()),
    );
    this.#ports.clear();
    this.store.db.close();
  }
}
module.exports = { TriCore, keyOf, openStore };
