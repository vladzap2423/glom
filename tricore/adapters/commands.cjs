const fs = require("node:fs/promises");
const { media } = require("../media.cjs");
const { maxBytes } = require("../content.cjs");
const send = require("./td-send.cjs");

const shared = ["edit", "deleteMessage", "pin", "sendAlbum"];
const available = {
  Telegram: [...shared, "forward", "typing", "sendLocation", "sendContact"],
  WhatsApp: [...shared, "typing", "sendLocation", "sendContact"],
  MAX: [...shared, "forward"],
};
const capabilities = (source) =>
  Object.hasOwn(available, source) ? [...available[source]] : [];

function numeric(id) {
  const value = Number(id);
  if (!/^-?\d+$/.test(id) || !value || !Number.isSafeInteger(value))
    throw Error("Invalid identifier");
  return value;
}

function check(chat, request, source, account) {
  if (
    !account ||
    chat.s !== source ||
    chat.a !== account ||
    chat.k !== JSON.stringify([source, account, chat.id]) ||
    !capabilities(source).includes(request.op)
  )
    throw Error("Command unavailable");
  if (request.op === "forward") {
    const target = request.to;
    if (target?.s !== source || target.a !== account ||
        target.k !== JSON.stringify([source, account, target.id]))
      throw Error("Invalid destination");
  }
}

async function album(files) {
  if (!Array.isArray(files) || files.length < 2 || files.length > 10)
    throw Error("Invalid album");
  return Promise.all(files.map(async (file) => {
    const format = media(file);
    const stat = await fs.stat(file);
    if (!["photo", "video"].includes(format.kind) ||
        !stat.isFile() || !stat.size || stat.size > maxBytes)
      throw Error("Invalid album media");
    return { file, ...format };
  }));
}

const inputText = (text) => ({
  _: "inputMessageText",
  text: { _: "formattedText", text, entities: [] },
});

async function telegram(client, chat, p) {
  const chat_id = numeric(chat.id);
  const invoke = (args) => client.invoke(args);
  const message_id = p.id === undefined ? undefined : numeric(p.id);
  let result;
  switch (p.op) {
    case "edit":
      result = await invoke({ _: "editMessageText", chat_id, message_id,
        input_message_content: inputText(p.text) });
      if (result?.id !== message_id || result.chat_id !== chat_id) throw Error("Unexpected edit");
      break;
    case "deleteMessage":
      result = await invoke({ _: "deleteMessages", chat_id,
        message_ids: [message_id], revoke: true });
      break;
    case "pin":
      result = await invoke({ _: "pinChatMessage", chat_id, message_id,
        disable_notification: true, only_for_self: false });
      break;
    case "typing":
      result = await invoke({ _: "sendChatAction", chat_id,
        action: { _: "chatActionTyping" } });
      break;
    case "forward":
      await send.batch(client, { _: "forwardMessages", chat_id: numeric(p.to.id),
        from_chat_id: chat_id, message_ids: [message_id] }, 1);
      return { note: "Telegram подтвердил пересылку" };
    case "sendLocation":
      await send(client, { _: "sendMessage", chat_id, input_message_content: {
        _: "inputMessageLocation",
        location: { _: "location", latitude: p.latitude, longitude: p.longitude },
      } });
      return { note: "Telegram подтвердил отправку" };
    case "sendContact":
      await send(client, { _: "sendMessage", chat_id, input_message_content: {
        _: "inputMessageContact",
        contact: { _: "contact", first_name: p.name, phone_number: p.phone },
      } });
      return { note: "Telegram подтвердил отправку" };
    case "sendAlbum": {
      const items = await album(p.files);
      const input_message_contents = items.map(({ file, kind }) => {
        const input = { _: "inputFileLocal", path: file };
        return kind === "photo"
          ? { _: "inputMessagePhoto", photo: { _: "inputPhoto", photo: input } }
          : { _: "inputMessageVideo", video: { _: "inputVideo", video: input } };
      });
      await send.batch(client, { _: "sendMessageAlbum", chat_id, input_message_contents },
        items.length, 85000);
      return { note: "Telegram подтвердил отправку альбома" };
    }
    default:
      throw Error("Unsupported command");
  }
  if (p.op !== "edit" && result?._ !== "ok") throw Error("Unconfirmed command");
  return { note: "Telegram принял команду" };
}

async function whatsapp(socket, chat, p, read, pinType, current) {
  const accepted = { note: "Принято клиентом WhatsApp · доставка не подтверждена" };
  let key;
  if (["edit", "deleteMessage", "pin"].includes(p.op)) {
    key = JSON.parse(await read("quote:" + JSON.stringify([chat.k, p.id])));
    if (key?.id !== p.id || key.remoteJid !== chat.id ||
        typeof key.fromMe !== "boolean" ||
        (chat.id.endsWith("@g.us") && !key.fromMe && !key.participant))
      throw Error("Invalid message key");
    if (p.op === "edit" && !key.fromMe) throw Error("Can't edit this message");
  }
  async function sendMessage(content, record = false) {
    if (!current()) throw Error("Session changed");
    const result = await socket.sendMessage(chat.id, content);
    if (!result?.key?.id || result.key.remoteJid !== chat.id || !result.key.fromMe)
      throw Error("Unconfirmed submission");
    if (record && current()) socket.record([result]);
    return result;
  }
  switch (p.op) {
    case "edit":
      await sendMessage({ edit: key, text: p.text });
      break;
    case "deleteMessage":
      await sendMessage({ delete: key });
      break;
    case "pin":
      await sendMessage({ pin: key, type: pinType, time: 86400 });
      break;
    case "typing":
      if (!current()) throw Error("Session changed");
      await socket.sendPresenceUpdate("composing", chat.id);
      break;
    case "sendLocation":
      await sendMessage({ location: { degreesLatitude: p.latitude,
        degreesLongitude: p.longitude } }, true);
      break;
    case "sendContact": {
      const name = p.name.replace(/[\\;,\r\n]/g, (char) =>
        /[\r\n]/.test(char) ? "\\n" : "\\" + char);
      const phone = p.phone.replace(/[^\d+]/g, "");
      const vcard = ["BEGIN:VCARD", "VERSION:3.0", "FN:" + name,
        "TEL;TYPE=CELL:" + phone, "END:VCARD"].join("\r\n");
      await sendMessage({ contacts: { displayName: p.name,
        contacts: [{ displayName: p.name, vcard }] } }, true);
      break;
    }
    case "sendAlbum": {
      const items = await album(p.files);
      const images = items.filter(({ kind }) => kind === "photo").length;
      const parent = await sendMessage({ album: {
        expectedImageCount: images, expectedVideoCount: items.length - images,
      } });
      for (const { file, kind, mimeType } of items) {
        const field = kind === "photo" ? "image" : "video";
        await sendMessage({ [field]: { url: file }, mimetype: mimeType,
          albumParentKey: parent.key }, true);
      }
      break;
    }
    default:
      throw Error("Unsupported command");
  }
  return accepted;
}

module.exports = { capabilities, check, album, telegram, whatsapp };
