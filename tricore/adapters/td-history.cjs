// Persist a boundary only after all pages up to the last completed head have arrived.
module.exports = async function history(d, k, id, invoke, record, closing) {
  const saved = d.all("select head from checkpoints where k=?", k)[0]?.head;
  const visited = new Set();
  let cursor = 0,
    newest,
    done = false;
  for (let pages = 0; !closing(); pages++) {
    const { messages } = await invoke({
      _: "getChatHistory",
      chat_id: id,
      from_message_id: cursor,
      offset: 0,
      limit: 100,
      only_local: false,
    });
    newest ??= messages.find((m) => !m.sending_state)?.id;
    for (const m of messages) record(m);
    if (messages.some((m) => String(m.id) === saved) || !messages.length) {
      done = !messages.length ? !saved : true;
      break;
    }
    if (visited.has(messages.at(-1).id)) break;
    visited.add(messages.at(-1).id);
    cursor = messages.at(-1).id;
    if (pages % 12 === 11) await new Promise((r) => setTimeout(r, 150));
  }
  d.run("update chats set gap=? where k=?", done ? 0 : 1, k);
  if (done && newest)
    d.run("insert or replace into checkpoints values(?,?)", k, String(newest));
};
