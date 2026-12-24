const test = require("node:test");
const assert = require("node:assert/strict");
const { EventEmitter } = require("node:events");
const fs = require("node:fs");
const path = require("node:path");
const os = require("node:os");
const { openStore, TriCore } = require("../index.cjs");
const assets = require("../adapters/assets.cjs");
const { wa, telegram } = require("../content.cjs");

function fixture(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "pingvela-media-"));
  const d = openStore("live", false, dir, { plaintextFixture: true });
  const core = new TriCore(d);
  t.after(async () => { await core.close(); fs.rmSync(dir, { recursive: true, force: true }); });
  return { d, core, dir };
}

test("Telegram releases managed download files and refuses paths outside the cache", async t => {
  const { dir } = fixture(t);
  const mediaDir = path.join(dir, "media");
  fs.mkdirSync(mediaDir);
  const bytes = Buffer.from("fixture");
  const managed = path.join(mediaDir, "photo");
  const outside = path.join(dir, "outside");
  fs.writeFileSync(managed, bytes);
  fs.writeFileSync(outside, bytes);
  let downloaded = managed;
  const deleted = [];
  const client = {
    async invoke(request) {
      if (request._ === "getChat") return { photo: { small: { id: 5 } } };
      if (request._ === "downloadFile")
        return { local: { path: downloaded, is_downloading_completed: true } };
      if (request._ === "deleteFile") deleted.push(request.file_id);
    },
  };
  const fetch = () => assets.td(client, { id: "1" }, { op: "avatar" }, mediaDir);
  assert.deepEqual(await fetch(), bytes);
  assert.deepEqual(deleted, [5]);
  assert.equal(fs.existsSync(managed), false);
  downloaded = outside;
  await assert.rejects(fetch(), /Unexpected Telegram download path/);
  assert.deepEqual(fs.readFileSync(outside), bytes);
});

test("late names update only linked senders in their account", async t => {
  const { d, core } = fixture(t);
  const k = d.chat("Telegram", "a", "1", "Группа");
  const other = d.chat("Telegram", "b", "1", "Группа");
  const names = require("../adapters/td-names.cjs")(d, "a", async () =>
    ({ id: 42, first_name: "Лена", last_name: "Орлова" }), () => false);
  const sender = names.sender({ sender_id: { user_id: 42 } });
  d.msg(k, "1", 7, sender.name, "Текст");
  d.msg(other, "1", 7, sender.name, "Текст");
  names.link(k, "1", sender.peer);
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(core.messages(k)[0].author, "Лена Орлова");
  assert.equal(core.messages(other)[0].author, "42");
  names.user({ id: 42, first_name: "Елена" });
  assert.equal(core.search("Текст").find(m => m.k === k).author, "Елена");
  const contacts = require("../adapters/contacts.cjs")(d, "a");
  const group = d.chat("WhatsApp", "a", "1@g.us", "Семья");
  d.msg(group, "2", 9, "42@lid", "Привет");
  contacts.link(group, "2", "42@lid");
  contacts.update({ id: "42@lid", name: "Даша" });
  assert.equal(core.messages(group)[0].author, "Даша");
  assert.equal(contacts.author("42@lid", "Псевдоним"), "Даша");
  await core.manage("deleteChat", { k: group, lastId: "2" });
  assert.equal(d.all("select * from message_senders where k=?", group).length, 0);
});

test("Telegram and WhatsApp route photo, music and voice to distinct payloads", async t => {
  const { dir } = fixture(t);
  const td = new EventEmitter();
  let payload, waPayload;
  td.invoke = async req => {
    if (req._ === "getChat") return { id: 7 };
    payload = req.input_message_content;
    return { id: 10, chat_id: 7, is_outgoing: true };
  };
  const sock = { async sendMessage(id, body) { waPayload = body; return {}; }, record() {} };
  for (const [kind, name, type, field] of [
    ["voice", "a.ogg", "inputMessageVoiceNote", "audio"],
    ["audio", "song.mp3", "inputMessageAudio", "audio"],
    ["photo", "pic.png", "inputMessagePhoto", "image"],
  ]) {
    const file = path.join(dir, name);
    fs.writeFileSync(file, "fixture");
    const request = { op: "upload", file, kind, duration: 3, caption: "" };
    await assets.td(td, { id: "7" }, request);
    assert.equal(payload._, type);
    await assets.wa(sock, { id: "7" }, request);
    assert.equal(waPayload[field].toString(), "fixture");
    if (field === "audio") {
      assert.equal(waPayload.ptt, kind === "voice");
      assert.equal(waPayload.seconds, 3);
      const media = kind === "voice" ? payload.voice_note : payload.audio;
      assert.equal(media.duration, 3);
      assert.equal(media._, kind === "voice" ? "inputVoiceNote" : "inputAudio");
    }
  }
  assert.equal(wa({ audioMessage: { ptt: true, mimetype: "audio/ogg; codecs=opus" } }).meta.files[0].mimeType, "audio/ogg; codecs=opus");
  assert.equal(telegram({ content: { _: "messagePhoto", photo: { sizes: [] } } }).meta.files[0].mimeType, "image/jpeg");
});

test("explicit WebP stickers and MP4 animations use native Telegram and WhatsApp payloads", async t => {
  const { dir } = fixture(t);
  const td = new EventEmitter();
  let telegramPayload, whatsappPayload;
  td.invoke = async req => {
    if (req._ === "getChat") return { id: 7 };
    telegramPayload = req.input_message_content;
    return { id: 10, chat_id: 7, is_outgoing: true };
  };
  const sock = {
    async sendMessage(id, body) { whatsappPayload = body; return {}; },
    record() {},
  };
  const chat = { id: "7" };
  const webp = Buffer.from("UklGRiIAAABXRUJQVlA4IBYAAAAwAQCdASoBAAEADsD+JaQAA3AAAAAA", "base64");
  const mp4Header = Buffer.from("00000018667479706d7034320000000069736f6d6d703432", "hex");
  const sticker = path.join(dir, "sticker.webp");
  const animation = path.join(dir, "loop.mp4");
  fs.writeFileSync(sticker, webp);
  fs.writeFileSync(animation, mp4Header);
  const stickerRequest = { op: "upload", file: sticker, kind: "sticker", caption: "" };

  await assets.td(td, chat, stickerRequest);
  assert.deepEqual(telegramPayload, {
    _: "inputMessageSticker",
    sticker: { _: "inputSticker", sticker: { _: "inputFileLocal", path: sticker }, width: 1, height: 1 },
  });
  await assets.wa(sock, chat, stickerRequest);
  assert.deepEqual(whatsappPayload, { sticker: webp, mimetype: "image/webp",
    isAnimated: false, width: 1, height: 1 });

  const animationRequest = { op: "upload", file: animation, kind: "animation", duration: 2, caption: "Loop" };
  await assets.td(td, chat, animationRequest);
  assert.equal(telegramPayload._, "inputMessageAnimation");
  assert.equal(telegramPayload.animation.duration, 2);
  assert.equal(telegramPayload.caption.text, "Loop");
  await assets.wa(sock, chat, animationRequest);
  assert.deepEqual(whatsappPayload.video, mp4Header);
  assert.equal(whatsappPayload.gifPlayback, true);
  assert.equal(whatsappPayload.mimetype, "video/mp4");
  await assets.wa(sock, chat, { ...animationRequest, kind: undefined });
  assert.equal(whatsappPayload.gifPlayback, undefined);

  await assert.rejects(assets.td(td, chat, { ...stickerRequest, caption: "unsupported" }), /caption/);
  const brokenWebp = path.join(dir, "broken.webp");
  fs.writeFileSync(brokenWebp, mp4Header);
  await assert.rejects(assets.wa(sock, chat, { ...stickerRequest, file: brokenWebp }), /WebP/);
  assert.throws(() => require("../media.cjs").validateUpload(webp, "animation"), /MP4/);
});

test("received animations retain video metadata and provider file references", () => {
  const file = { id: 23, expected_size: 1000 };
  const animation = telegram({ content: { _: "messageAnimation", animation: {
    animation: file, duration: 2, mime_type: "image/gif", file_name: "loop.gif",
  } } });
  assert.equal(animation.file, file);
  assert.equal(animation.meta.files[0].kind, "video");
  assert.equal(animation.meta.files[0].mimeType, "image/gif");
  const sticker = telegram({ content: { _: "messageSticker", sticker: {
    sticker: file, format: { _: "stickerFormatWebp" },
  } } });
  assert.equal(sticker.file, file);
  assert.equal(sticker.meta.files[0].mimeType, "image/webp");
  const videoMessage = { gifPlayback: true, seconds: 2 };
  const whatsapp = wa({ videoMessage });
  assert.equal(whatsapp.type, "video");
  assert.equal(whatsapp.payload, videoMessage);
  assert.equal(whatsapp.meta.files[0].mimeType, "video/mp4");
  assert.equal(wa({ stickerMessage: {} }).meta.files[0].mimeType, "image/webp");
});

test("MAX rejects explicit sticker and animation uploads before dispatch", async t => {
  const { d, dir } = fixture(t);
  const max = require("../adapters/max.cjs")(d, dir, {});
  t.after(() => max.close());
  for (const kind of ["animation", "sticker"])
    await assert.rejects(max.action({ s: "MAX" }, { op: "upload", kind }), /does not support/);
});
