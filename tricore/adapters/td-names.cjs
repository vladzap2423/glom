module.exports = function directory(d, account, invoke, closing) {
  const links = require("./senders.cjs")(d, "Telegram", account);
  const known = new Map(), pending = new Set(), queue = [];
  let running = 0;
  function save(key, text) {
    if (!text || known.get(key) === text || closing()) return;
    known.set(key, text);
    links.rename(key, text);
  }
  function user(u) {
    save("user:" + u.id, [u.first_name, u.last_name].filter(Boolean).join(" ").trim()
      || u.usernames?.active_usernames?.[0] || u.phone_number);
  }
  function title(id, name) { save("chat:" + id, name); }
  function drain() {
    while (running < 4 && queue.length && !closing()) {
      const { peer, request } = queue.shift();
      running++;
      invoke(request).then(result => {
        if (known.has(peer)) return;
        if (request._ === "getUser") user(result);
        else title(result.id, result.title);
      }).catch(() => {}).finally(() => {
        running--;
        pending.delete(peer);
        drain();
      });
    }
  }
  function sender(m) {
    if (m.is_outgoing) return { name: "Вы" };
    const uid = m.sender_id?.user_id, id = uid || m.sender_id?.chat_id || m.chat_id;
    const peer = (uid ? "user:" : "chat:") + id;
    if (!known.has(peer) && !pending.has(peer)) {
      pending.add(peer);
      queue.push({ peer, request: uid ? { _: "getUser", user_id: uid } : { _: "getChat", chat_id: id } });
      drain();
    }
    return { peer, name: known.get(peer) || m.author_signature || String(id) };
  }
  return { user, title, sender, link: links.link };
};
