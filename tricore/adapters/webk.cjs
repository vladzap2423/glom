

// Runs in an isolated Chromium world. Read only rendered text and public DOM IDs.
function readPage() {
  const visible = (el) => el.getClientRects().length > 0;
  if (
    document.querySelector(".has-auth-pages") ||
    document.querySelector('[class*="_qrContainer"]')
  )
    return { login: true };
  const text = (el) => el?.innerText?.trim() || "";
  const rows = [],
    messages = [];
  for (const el of document.querySelectorAll(
    "#column-left .chatlist-chat[data-peer-id]",
  )) {
    if (
      !visible(el) ||
      el.closest(".search-super,.search-results") ||
      el.querySelector(".draft,.is-draft")
    )
      continue;
    const title = text(el.querySelector(".user-title,.peer-title"));
    const preview = el.querySelector(
      ".dialog-subtitle .row-subtitle,.dialog-subtitle",
    );
    const badge = text(
      el.querySelector(".unread-badge,.badge-unread,.dialog-subtitle .badge"),
    );
    if (title)
      rows.push({
        id: el.dataset.peerId,
        title: title.slice(0, 200),
        preview:
          preview?.querySelector(".user-typing") ||
          preview?.classList.contains("user-typing")
            ? null
            : text(preview).slice(0, 240),
        n: /^\d+$/.test(badge) ? Number(badge) : 0,
        clock: text(el.querySelector(".message-time")).slice(0, 32),
      });
    if (rows.length >= 300) break;
  }
  for (const el of document.querySelectorAll(
    "#column-center .bubble[data-peer-id][data-mid][data-timestamp]",
  )) {
    if (
      !visible(el) ||
      el.closest(".is-protected,.no-forwards,.is-no-forwards") ||
      el.matches(".is-sending,.is-service")
    )
      continue;
    const node = el.querySelector(".message");
    if (!node) continue;
    const copy = node.cloneNode(true);
    copy
      .querySelectorAll(
        ".time,.reactions,.reply,.name,.webpage,.message-time,button",
      )
      .forEach((n) => n.remove());
    copy.querySelectorAll("br").forEach((n) => n.replaceWith("\n"));
    copy.querySelectorAll("img[alt]").forEach((n) => n.replaceWith(n.alt));
    const body = copy.textContent.trim().slice(0, 16000);
    if (body)
      messages.push({
        peer: el.dataset.peerId,
        id: el.dataset.mid,
        t: Number(el.dataset.timestamp) * 1000,
        author: el.classList.contains("is-out")
          ? "Вы"
          : text(el.querySelector(".name")).slice(0, 150),
        body,
      });
    if (messages.length >= 500) break;
  }
  return { rows, messages, online: navigator.onLine };
}
function sync(d, account, page, now = Date.now()) {
  const valid = (x) => typeof x === "string" && /^-?[1-9]\d{0,19}$/.test(x);
  if (!page.rows?.length && !page.messages?.length) return false;
  const key = (id) => JSON.stringify(["Telegram", account, id]);
  d.db.exec("begin immediate");
  try {
    for (const row of page.rows) {
      if (!valid(row.id) || !row.title) continue;
      const k = key(row.id);
      if (d.all("select 1 from removed_chats where k=? and hidden=1", k).length)
        continue;
      const old = d.all("select * from web_previews where k=?", k)[0];
      if (old && row.preview === null) continue;
      const changed =
        old && (old.preview !== row.preview || old.clock !== row.clock);
      if (changed && row.n > 0) d.run("delete from read_marks where k=?", k);
      d.chat("Telegram", account, row.id, row.title, row.n);
      d.run("update chats set gap=1 where k=?", k);
      d.run(
        "insert or replace into web_previews values(?,?,?,?)",
        k,
        row.preview || "",
        row.clock,
        changed ? now : old?.stamp || 0,
      );
    }
    for (const m of page.messages) {
      if (
        !valid(m.peer) ||
        !valid(m.id) ||
        !Number.isSafeInteger(m.t) ||
        m.t <= 0 ||
        !m.body
      )
        continue;
      const k = key(m.peer),
        c = d.all("select title from chats where k=?", k)[0];
      if (c) d.msg(k, m.id, m.t, m.author || c.title, m.body);
    }
    d.db.exec("commit");
    return true;
  } catch (e) {
    d.db.exec("rollback");
    throw e;
  }
}
module.exports = { readPage, sync };
