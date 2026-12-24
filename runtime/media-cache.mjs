import content from "../tricore/content.cjs";

export function createMediaCache(db) {
  const message = db.prepare(`
    select m.t, m.author, m.body, d.meta from msgs m
    join chats c using(k) left join details d on d.k=m.k and d.id=m.id
    where m.k=? and m.id=?
  `);
  const read = db.prepare(`
    select data from media_cache mc join chats c on c.k=mc.chat
    where chat=? and message=? and attachment=?
  `);
  const write = db.prepare("insert or ignore into media_cache(chat,message,attachment,data) values(?,?,?,?)");
  const save = db.transaction((key, before, bytes) => {
    if (JSON.stringify(message.get(key[0], key[1])) !== before) throw Error("Message changed");
    write.run(...key, bytes);
  }).immediate;

  return async (chat, request, download, available) => {
    const key = [chat.k, request.id, request.index ?? 0];
    if (!available()) throw Error("Slot unavailable");
    const cached = read.get(...key);
    if (cached) return cached.data;
    const current = message.get(key[0], key[1]);
    if (!current) throw Error("Unknown message");
    const before = JSON.stringify(current);
    const bytes = await download();
    if (!available()) throw Error("Slot unavailable");
    if (!Buffer.isBuffer(bytes) || !bytes.length || bytes.length > content.maxBytes)
      throw Error("Invalid media response");
    save(key, before, bytes);
    return bytes;
  };
}
