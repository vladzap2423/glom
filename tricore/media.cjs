const path = require("node:path");

const formats = {
  photo: { jpg: "image/jpeg", jpeg: "image/jpeg", png: "image/png" },
  audio: { mp3: "audio/mpeg", m4a: "audio/mp4", aac: "audio/aac", wav: "audio/wav",
    ogg: "audio/ogg", opus: "audio/ogg; codecs=opus", flac: "audio/flac" },
  video: { mp4: "video/mp4" },
  animation: { mp4: "video/mp4" },
  sticker: { webp: "image/webp" },
  voice: { ogg: "audio/ogg; codecs=opus", opus: "audio/ogg; codecs=opus" },
  document: {},
};
function media(file, requested, duration = 0) {
  const ext = path.extname(file).slice(1).toLowerCase();
  const kind = requested ?? ["photo", "audio", "video"].find(k => Object.hasOwn(formats[k], ext)) ?? "document";
  if (!Object.hasOwn(formats, kind) ||
      (kind !== "document" && !Object.hasOwn(formats[kind], ext)) ||
      !Number.isSafeInteger(duration) || duration < 0 || duration > 86400 ||
      (kind === "voice" && !duration))
    throw new TypeError("Invalid media");
  return { kind, duration, mimeType: kind === "document" ? "application/octet-stream" : formats[kind][ext] };
}

function checkVoice(bytes) {
  const start = 27 + bytes[26];
  return bytes.length >= start + 19 && bytes[4] === 0 && (bytes[5] & 2) !== 0 &&
    start > 27 && bytes[27] >= 19 && bytes[start + 9] === 1 &&
    bytes.toString("latin1", 0, 4) === "OggS" && bytes.toString("latin1", start, start + 8) === "OpusHead";
}

function staticWebp(bytes) {
  if (bytes.length < 20 || bytes.toString("ascii", 0, 4) !== "RIFF" ||
      bytes.toString("ascii", 8, 12) !== "WEBP" ||
      bytes.readUInt32LE(4) + 8 !== bytes.length)
    throw Error("Invalid WebP sticker");

  let dimensions;
  for (let offset = 12; offset < bytes.length;) {
    if (offset + 8 > bytes.length) throw Error("Invalid WebP sticker");
    const name = bytes.toString("ascii", offset, offset + 4);
    const start = offset + 8;
    const size = bytes.readUInt32LE(offset + 4);
    offset = start + size + (size % 2);
    if (offset > bytes.length) throw Error("Invalid WebP sticker");
    if (name === "ANIM" || name === "ANMF" ||
        (name === "VP8X" && (size !== 10 || bytes[start] & 0x02)))
      throw Error("Only static WebP stickers are supported");
    if (name === "VP8 ") {
      if (size < 10 || (bytes[start] & 1) ||
          bytes.toString("hex", start + 3, start + 6) !== "9d012a")
        throw Error("Invalid WebP sticker");
      dimensions = {
        width: bytes.readUInt16LE(start + 6) & 0x3fff,
        height: bytes.readUInt16LE(start + 8) & 0x3fff,
      };
    }
    if (name === "VP8L") {
      if (size < 5 || bytes[start] !== 0x2f) throw Error("Invalid WebP sticker");
      const encoded = bytes.readUInt32LE(start + 1);
      dimensions = { width: 1 + (encoded & 0x3fff), height: 1 + ((encoded >>> 14) & 0x3fff) };
    }
  }
  if (!dimensions?.width || !dimensions.height) throw Error("Invalid WebP sticker");
  return dimensions;
}

function validateUpload(bytes, kind, caption) {
  if (kind === "sticker") {
    if (caption) throw Error("Sticker captions are unsupported");
    return staticWebp(bytes);
  }
  if (kind === "animation") {
    if (bytes.length < 16 || bytes.toString("ascii", 4, 8) !== "ftyp")
      throw Error("Expected an MP4 animation");
    const size = bytes.readUInt32BE(0);
    if (size < 16 || size > bytes.length || size % 4 !== 0)
      throw Error("Invalid MP4 animation");
  }
}

module.exports = { media, checkVoice, validateUpload };
