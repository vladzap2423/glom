// One outbox per writable TriCore store. A runtime must own the store exclusively.
export function createOutbox(core, { isReady, timeoutMs = 30000, intervalMs = 1000 } = {}) {
  if (typeof isReady !== "function" || !Number.isSafeInteger(timeoutMs) || timeoutMs < 1 ||
      !Number.isSafeInteger(intervalMs) || intervalMs < 1 || core.readOnly)
    throw Error("Invalid outbox configuration");
  const { db } = core.store;
  db.exec(`create table if not exists text_outbox (
    request_id text primary key, chat_key text not null, body text not null,
    reply text, state text not null check(state in ('queued','sending','sent','uncertain','cancelled')),
    created_at integer not null, updated_at integer not null
  )`);
  // A prior process may have transmitted before it could record the result.
  db.prepare("update text_outbox set state='uncertain', updated_at=? where state='sending'").run(Date.now());
  const get = db.prepare("select * from text_outbox where request_id=?");
  const update = db.prepare("update text_outbox set state=?, updated_at=? where request_id=? and state=?");
  const item = row => row && ({
    requestId: row.request_id, key: row.chat_key, text: row.body, reply: row.reply ?? undefined,
    state: row.state, createdAt: row.created_at, updatedAt: row.updated_at,
  });
  let closed = false;
  const timers = new Map();
  const inFlight = new Set();
  function active() { if (closed) throw Error("Outbox closed"); }
  function change(id, from, to) {
    return update.run(to, Date.now(), id, from).changes > 0;
  }
  function find(id) {
    const row = get.get(id);
    if (!row) throw Error("Unknown request");
    return row;
  }
  function finish(id, state) {
    if (closed) return;
    const timer = timers.get(id);
    if (timer) clearTimeout(timer);
    timers.delete(id);
    change(id, "sending", state);
  }
  function dispatch(row) {
    const id = row.request_id;
    if (!change(id, "queued", "sending")) return;
    inFlight.add(row.chat_key);
    const timer = setTimeout(() => finish(id, "uncertain"), timeoutMs);
    timer.unref();
    timers.set(id, timer);
    // Defer invocation so flush never waits for the network.
    Promise.resolve().then(() => {
      if (closed) return;
      return core.send({ k: row.chat_key, text: row.body, reply: row.reply ?? undefined });
    }).then(() => finish(id, "sent"), () => finish(id, "uncertain"))
      .finally(() => inFlight.delete(row.chat_key));
  }
  function flush() {
    active();
    let ready = false;
    try { ready = isReady() === true; } catch { /* unavailable */ }
    if (!ready) return;
    for (const row of db.prepare("select * from text_outbox where state='queued' order by created_at, rowid").all()) {
      // TriCore permits one in-flight send per chat.
      if (inFlight.has(row.chat_key) || db.prepare("select 1 from text_outbox where chat_key=? and state='sending'").get(row.chat_key)) continue;
      dispatch(row);
    }
  }
  const interval = setInterval(flush, intervalMs);
  interval.unref();
  return {
    enqueue({ requestId, key, text, reply }) {
      active();
      if (typeof requestId !== "string" || !requestId.trim() || requestId.length > 200 ||
          typeof key !== "string" || !key.trim() || typeof text !== "string" ||
          !text.trim() || text.length > 4000 ||
          (reply != null && (typeof reply !== "string" || !reply.trim())))
        throw Error("Invalid outbox request");
      const now = Date.now();
      db.prepare(`insert or ignore into text_outbox
        (request_id,chat_key,body,reply,state,created_at,updated_at) values(?,?,?,?,'queued',?,?)`)
        .run(requestId, key, text, reply ?? null, now, now);
      const row = find(requestId);
      if (row.chat_key !== key || row.body !== text || row.reply !== (reply ?? null))
        throw Error("Request ID conflict");
      return item(row);
    },
    list() {
      active();
      return db.prepare("select * from text_outbox order by created_at, rowid").all().map(item);
    },
    cancel(requestId) {
      active();
      find(requestId);
      change(requestId, "queued", "cancelled");
      return item(find(requestId));
    },
    resolve(requestId, delivered) {
      active();
      if (typeof delivered !== "boolean") throw Error("Invalid resolution");
      const row = find(requestId);
      if (row.state !== "uncertain") throw Error("Request is not uncertain");
      change(requestId, "uncertain", delivered ? "sent" : "cancelled");
      return item(find(requestId));
    },
    flush,
    close() {
      if (closed) return;
      clearInterval(interval);
      db.prepare("update text_outbox set state='uncertain', updated_at=? where state='sending'").run(Date.now());
      closed = true;
      for (const timer of timers.values()) clearTimeout(timer);
      timers.clear();
    },
  };
}
