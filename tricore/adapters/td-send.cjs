// Correlate TDLib's temporary IDs with the final outgoing messages in this chat.
async function send(client, request, timeout, count) {
  const chatId = request.chat_id;
  if (!Number.isSafeInteger(chatId) || !chatId) throw Error("Invalid chat");
  const chat = await client.invoke({ _: "getChat", chat_id: chatId });
  if (chat?.id !== chatId) throw Error("Wrong recipient");
  const early = new Map(), pending = new Map();
  let invoked = false, timer;
  function update(u) {
    if (!["updateMessageSendSucceeded", "updateMessageSendFailed"].includes(u._)
      || u.message?.chat_id !== chatId) return;
    if (!invoked) early.set(u.old_message_id, u);
    else pending.get(u.old_message_id)?.(u);
  }
  client.on("update", update);
  try {
    const receipt = await client.invoke(request);
    const messages = count === undefined ? [receipt] : receipt?.messages;
    if (!Array.isArray(messages) || messages.length !== (count ?? 1) ||
        new Set(messages.map((message) => message?.id)).size !== messages.length)
      throw Error("Unexpected receipt");
    invoked = true;
    timer = setTimeout(() => {
      for (const finish of pending.values()) finish(null);
    }, timeout);
    return await Promise.all(messages.map(async (m) => {
      if (!m?.id || m.chat_id !== chatId || !m.is_outgoing)
        throw Error("Unexpected receipt");
      if (!m.sending_state) return m;
      if (m.sending_state._ !== "messageSendingStatePending") throw Error("Send failed");
      const u = early.get(m.id) || await new Promise((resolve) => pending.set(m.id, resolve));
      if (u?._ !== "updateMessageSendSucceeded" || !u.message.is_outgoing ||
          !u.message.id || u.message.sending_state) throw Error("Unconfirmed");
      return u.message;
    }));
  } finally {
    clearTimeout(timer);
    client.off("update", update);
    for (const finish of pending.values()) finish(null);
  }
}

module.exports = async (client, request, timeout = 18000) =>
  (await send(client, request, timeout))[0];
module.exports.batch = (client, request, count, timeout = 18000) =>
  send(client, request, timeout, count);
