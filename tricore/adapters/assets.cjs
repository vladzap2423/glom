const fs = require("node:fs/promises"),
  path = require("node:path");
const { media, validateUpload } = require("../media.cjs");
const { telegram, collect, maxBytes } = require("../content.cjs");
async function local(pathname) {
  const stat = await fs.stat(pathname);
  if (!stat.isFile() || stat.size > maxBytes) throw Error();
  const data = await fs.readFile(pathname);
  if (data.length > maxBytes) throw Error();
  return data;
}
async function td(client, c, p, filesDirectory) {
  const chat_id = Number(c.id),
    message_id = Number(p.id);
  const invoke = (arg) => client.invoke(arg);
  if (p.op === "react") {
    await invoke({
      _: "addMessageReaction",
      chat_id,
      message_id,
      reaction_type: { _: "reactionTypeEmoji", emoji: p.emoji },
      is_big: false,
      update_recent_reactions: false,
    });
    return { note: "Реакция принята" };
  }
  if (p.op === "upload") {
    const { kind, duration } = media(p.file, p.kind, p.duration);
    const dimensions = ["sticker", "animation"].includes(kind)
      ? validateUpload(await local(p.file), kind, p.caption)
      : undefined;
    const input = { _: "inputFileLocal", path: p.file };
    const caption = { _: "formattedText", text: p.caption, entities: [] };
    const input_message_content = {
      photo: { _: "inputMessagePhoto", photo: { _: "inputPhoto", photo: input }, caption },
      video: { _: "inputMessageVideo", video: { _: "inputVideo", video: input, duration }, caption },
      voice: { _: "inputMessageVoiceNote", voice_note: { _: "inputVoiceNote", voice_note: input, duration }, caption },
      audio: { _: "inputMessageAudio", audio: { _: "inputAudio", audio: input, duration }, caption },
      sticker: { _: "inputMessageSticker", sticker: { _: "inputSticker", sticker: input, ...dimensions } },
      animation: { _: "inputMessageAnimation", animation: { _: "inputAnimation", animation: input, duration }, caption },
      document: { _: "inputMessageDocument", document: { _: "inputDocument", document: input }, caption },
    }[kind];
    await require("./td-send.cjs")(client, {
      _: "sendMessage",
      chat_id,
      input_message_content,
      ...(p.id
        ? { reply_to: { _: "inputMessageReplyToMessage", message_id } }
        : {}),
    }, 85000);
    return { note: "Принято Telegram" };
  }
  const file =
    p.op === "avatar"
      ? (await invoke({ _: "getChat", chat_id })).photo?.small
      : telegram(await invoke({ _: "getMessage", chat_id, message_id })).file;
  if (!file || Math.max(file.size || 0, file.expected_size || 0) > maxBytes)
    throw Error();
  const f = await invoke({
    _: "downloadFile",
    file_id: file.id,
    priority: 16,
    offset: 0,
    limit: maxBytes + 1,
    synchronous: true,
  });
  if (!filesDirectory) {
    if (!f.local?.is_downloading_completed) throw Error();
    return local(f.local.path);
  }
  let downloaded;
  try {
    if (f.local?.path) {
      const directory = await fs.realpath(filesDirectory);
      const filename = await fs.realpath(f.local.path);
      const relative = path.relative(directory, filename);
      if (!relative || relative === ".." || relative.startsWith(".." + path.sep) || path.isAbsolute(relative))
        throw Error("Unexpected Telegram download path");
      downloaded = filename;
    }
    if (!f.local?.is_downloading_completed || !downloaded) throw Error();
    return await local(downloaded);
  } finally {
    if (downloaded) {
      await invoke({ _: "deleteFile", file_id: file.id }).catch(() => {});
      await fs.rm(downloaded, { force: true });
    }
  }
}
async function wa(sock, c, p, read, agent) {
  const b = await import("../../vendor/baileys/lib/index.js");
  const decode = (x) => JSON.parse(x, b.BufferJSON.reviver);
  if (p.op === "avatar") {
    const url = new URL(await sock.profilePictureUrl(c.id, "preview"));
    if (
      url.protocol !== "https:" ||
      !/(^|\.)whatsapp\.(net|com)$/.test(url.hostname) ||
      url.username ||
      url.password ||
      url.port
    )
      throw Error();
    return collect(
      await b.getHttpStream(url.href, {
        agent,
        isAllowedRedirect: () => false,
      }),
    );
  }
  const ref = JSON.stringify([c.k, p.id]);
  if (p.op === "download") {
    const item = decode(await read("media:" + ref));
    if (
      !item ||
      !["image", "audio", "video", "document", "sticker"].includes(item.type)
    )
      throw Error();
    if (Number(item.data.fileLength) > maxBytes) throw Error();
    return collect(
      await b.downloadContentFromMessage(item.data, item.type, { agent }),
    );
  }
  const key = p.id ? decode(await read("quote:" + ref)) : null;
  if (p.id && (!key || key.remoteJid !== c.id || key.id !== p.id))
    throw Error();
  let msg;
  if (p.op === "react")
    msg = await sock.sendMessage(c.id, { react: { key, text: p.emoji } });
  else {
    const fileName = path.basename(p.file),
      data = await local(p.file);
    const { kind, mimeType, duration } = media(fileName, p.kind, p.duration);
    const dimensions = validateUpload(data, kind, p.caption);
    const field = { photo: "image", voice: "audio", animation: "video" }[kind] ?? kind;
    const payload = kind === "sticker"
      ? { sticker: data, mimetype: mimeType, isAnimated: false, ...dimensions }
      : {
          [field]: data, caption: p.caption, fileName, mimetype: mimeType,
          ...(field === "audio" ? { ptt: kind === "voice" } : {}),
          ...(kind === "animation" ? { gifPlayback: true } : {}),
          ...(duration ? { seconds: duration } : {}),
        };
    msg = await sock.sendMessage(
      c.id,
      payload,
      key ? { quoted: { key, message: { conversation: " " } } } : {},
    );
  }
  if (!msg) throw Error();
  sock.record([msg]);
  return { note: "Принято WhatsApp" };
}
module.exports = { td, wa };
