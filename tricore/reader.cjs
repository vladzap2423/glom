const { parentPort, workerData } = require("node:worker_threads");
const { TriCore, openStore } = require("./index.cjs");
const mode = workerData.mode;
const core = new TriCore(openStore(mode, true, workerData.root, workerData.key && {key:Buffer.from(workerData.key)}), {
  readOnly: true,
});
let previousView;
function snippet(body, q) {
  if (!body || !q) return null;
  const i = body.toLowerCase().indexOf(q);
  if (i < 0) return null;
  const start = Math.max(0, i - 45);
  const end = Math.min(body.length, i + q.length + 100);
  return (
    (start ? "…" : "") + body.slice(start, end) + (end < body.length ? "…" : "")
  );
}
function read(op, p = {}) {
  if (op === "history")
    return core.messages(p.k, { before: p.before, query: p.query, take: 60 });
  if (op !== "view") throw Error();
  const version = core.store.all("pragma data_version")[0].data_version;
  const stamp = JSON.stringify([version, p]);
  if (previousView?.stamp === stamp) return previousView.result;
  const q = (p.query || "").trim().toLowerCase();
  const chats = core.chats({
    source: p.source,
    unread: p.unread,
    query: q,
    take: 101,
    offset: p.offset,
  });
  const more = chats.length > 100;
  if (more) chats.pop();
  if (q) {
    // Limit the returned text before crossing the worker boundary.
    const match = core.store.db.prepare(
      "select body from msgs where k=? and instr(tri_fold(body),?) order by t desc,rowid desc limit 1",
    );
    for (const chat of chats) {
      const row = match.get(chat.k, q);
      chat.searchPreview = row ? snippet(row.body, q) : null;
    }
  }
  const current = chats.find((x) => x.k === p.key);
  const pinned =
    !current &&
    p.pinSelected === true &&
    p.unread &&
    !q &&
    typeof p.key === "string" &&
    p.key
      ? core.chats({ source: p.source, onlyKey: p.key, take: 1 })[0]
      : undefined;
  const selected = current || pinned || chats[0];
  if (selected) {
    const within = typeof p.within === "string" && p.within === selected.k;
    const query = within
      ? String(p.withinQuery || "").trim()
      : selected.searchPreview
        ? q
        : "";
    selected.history = core.messages(selected.k, { query, take: 60 });
    selected.match = query;
  }
  const result = {
    mode,
    chats,
    more,
    ...(pinned ? { pinned } : {}),
    status: core.status(),
  };
  previousView = { stamp, result };
  return result;
}
parentPort.on("message", ({ id, op, p }) => {
  try {
    core.store.db.exec("begin");
    const result = read(op, p);
    core.store.db.exec("commit");
    parentPort.postMessage({ id, result });
  } catch {
    if (core.store.db.isTransaction) core.store.db.exec("rollback");
    parentPort.postMessage({ id, failed: true });
  }
});
