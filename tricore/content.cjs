const kinds = ["photo", "video", "voice", "audio", "document", "sticker"];
const labels = {
  photo: "Фото",
  video: "Видео",
  voice: "Голосовое сообщение",
  audio: "Аудио",
  document: "Документ",
  sticker: "Стикер",
};
const maxBytes = 24 * 1024 * 1024;
function sanitize(x = {}) {
  const files = (Array.isArray(x.files) ? x.files : [])
    .slice(0, 20)
    .filter((f) => kinds.includes(f?.kind))
    .map((f) => ({
      kind: f.kind,
      ...(typeof f.mimeType === "string" && /^(?:image|audio|video)\/[a-z0-9.+-]{1,48}(?:; ?codecs=opus)?$/i.test(f.mimeType)
        ? { mimeType: f.mimeType } : {}),
      name: String(f.name || labels[f.kind])
        .replace(/[\x00-\x1f<>:"/\\|?*\u202a-\u202e\u2066-\u2069]/g, "_")
        .slice(0, 140),
      size:
        Number.isSafeInteger(Number(f.size)) && Number(f.size) > 0
          ? Number(f.size)
          : null,
      duration: Math.max(0, Number(f.duration) || 0),
      index: Number.isSafeInteger(f.index) ? f.index : 0,
    }));
  const reactions = (Array.isArray(x.reactions) ? x.reactions : [])
    .filter((r) => typeof r?.emoji === "string" && Number(r.count) > 0)
    .slice(0, 32)
    .map((r) => ({ emoji: r.emoji.slice(0, 24), count: Number(r.count) }));
  let card;
  if (typeof x.card?.url === "string" && x.card.url.length <= 2048) {
    try {
      const url = new URL(x.card.url);
      if (
        ["https:", "http:"].includes(url.protocol) &&
        !url.username &&
        !url.password
      )
        card = {
          url: url.href,
          host: url.hostname,
          title: String(x.card.title || "").slice(0, 180),
          description: String(x.card.description || "").slice(0, 320),
        };
    } catch {}
  }
  return {
    ...(card ? { card } : {}),
    files,
    reactions,
    ...(x.forward && typeof x.forward.author === "string"
      ? { forward: { author: x.forward.author.slice(0, 200) } }
      : {}),
    reply: x.reply ? String(x.reply).slice(0, 256) : null,
  };
}
function wa(x) {
  for (const [key, kind] of Object.entries({
    imageMessage: "photo",
    videoMessage: "video",
    audioMessage: x.audioMessage?.ptt ? "voice" : "audio",
    documentMessage: "document",
    stickerMessage: "sticker",
  })) {
    const m = x[key];
    if (!m) continue;
    return {
      type: key.slice(0, -7),
      payload: m,
      caption: m.caption,
      meta: sanitize({
        files: [
          {
            kind,
            name: m.fileName,
            mimeType: m.mimetype || (kind === "sticker" ? "image/webp"
              : kind === "video" && m.gifPlayback ? "video/mp4" : undefined),
            size: Number(m.fileLength),
            duration: m.seconds,
          },
        ],
        reply: m.contextInfo?.stanzaId,
      }),
    };
  }
  return {
    meta: sanitize({ reply: x.extendedTextMessage?.contextInfo?.stanzaId }),
  };
}
function telegram(m) {
  const x = m.content;
  const kind = {
    messagePhoto: "photo",
    messageVideo: "video",
    messageAnimation: "video",
    messageVoiceNote: "voice",
    messageAudio: "audio",
    messageDocument: "document",
    messageSticker: "sticker",
  }[x._];
  const key = x._ === "messageAnimation" ? "animation" : kind === "voice" ? "voice_note" : kind;
  const item = x[key];
  const file =
    kind === "photo"
      ? item?.sizes?.at(-1)?.photo
      : item?.[kind === "voice" ? "voice" : key];
  const reactions = m.interaction_info?.reactions?.reactions?.map((r) => ({
    emoji: r.type?.emoji,
    count: r.total_count,
  }));
  return {
    file,
    meta: sanitize({
      reply: m.reply_to?.message_id,
      reactions,
      files: kind
        ? [
            {
              kind,
              name: item?.file_name,
              mimeType: item?.mime_type || (kind === "photo" ? "image/jpeg"
                : x._ === "messageAnimation" ? "video/mp4"
                : item?.format?._ === "stickerFormatWebp" ? "image/webp"
                : item?.format?._ === "stickerFormatWebm" ? "video/webm" : undefined),
              size: file?.size || file?.expected_size,
              duration: item?.duration,
            },
          ]
        : [],
    }),
  };
}
function body(value, meta) {
  return (
    value ||
    meta.files
      .map(
        (f) =>
          "［" +
          labels[f.kind] +
          "］" +
          (f.name === labels[f.kind] ? "" : " " + f.name),
      )
      .join(" ") ||
    "［Вложение］"
  );
}
async function collect(stream) {
  const chunks = [];
  let n = 0;
  for await (const part of stream) {
    n += part.length;
    if (n > maxBytes) throw RangeError("File too large");
    chunks.push(part);
  }
  return Buffer.concat(chunks);
}
module.exports = { sanitize, wa, telegram, body, maxBytes, collect };
