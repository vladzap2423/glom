import { media } from "./cache.mjs";
import { createServer } from "node:http";
import { timingSafeEqual } from "node:crypto";
import { PingVelaError } from "@pingvela/sdk";

import { changes, watchRequest } from "./changes.mjs";
import { z } from "zod";
import { album, fileName, upload, uploadLimit } from "./files.mjs";

const string = value => typeof value === "string" && !!value.trim();
const integer = Number.isSafeInteger;
const take = n => integer(n) && n >= 1 && n <= 250;
const query = s => typeof s === "string";
const object = x => x !== null && typeof x === "object" && !Array.isArray(x);
const cursor = c => object(c) && integer(c.row) && integer(c.t);
const id = z.string().trim().min(1).max(512);
const text = z.string().trim().min(1).max(4000);
const command = z.discriminatedUnion("op", [
  z.strictObject({ op: z.literal("edit"), id, text }),
  z.strictObject({ op: z.literal("deleteMessage"), id }),
  z.strictObject({ op: z.literal("pin"), id }),
  z.strictObject({ op: z.literal("forward"), id, to: id }),
  z.strictObject({ op: z.literal("typing") }),
  z.strictObject({ op: z.literal("sendLocation"), latitude: z.number().min(-90).max(90), longitude: z.number().min(-180).max(180) }),
  z.strictObject({ op: z.literal("sendContact"), name: id.max(128), phone: z.string().regex(/^\+?[0-9]{3,15}$/) }),
  z.strictObject({ op: z.literal("sendAlbum"), files: z.array(z.strictObject({
    name: z.string().refine(fileName), base64: z.string().min(1),
  })).min(2).max(10) }),
]);
const requestId = x => string(x) && x.length <= 200;
const schemas = {
  command: { key: string, request: x => command.safeParse(x).success },
  capabilities: { key: string }, draft: { key: string },
  saveDraft: { key: string, text: x => query(x) && x.length <= 4000 },
  enqueue: { requestId, key: string, text: x => string(x) && x.length <= 4000, reply: string },
  outbox: {}, cancelQueued: { requestId }, resolveQueued: { requestId, delivered: x => typeof x === "boolean" },
  changes: { since: x => string(x) && x.length <= 160, waitMs: n => integer(n) && n >= 0 && n <= 20000 },
  upload: { kind: x => ["voice","audio","photo","video","document","sticker","animation"].includes(x),
    duration: n => integer(n) && n >= 0 && n <= 86400, key: string, name: fileName, base64: string, caption: s => query(s) && s.length <= 1024, reply: string },
  avatar: { key: string },
  download: { key: string, id: string, index: n => integer(n) && n >= -20 && n < 20 },
  markRead: { key: string, lastId: x => x === null || string(x), remote: x => typeof x === "boolean" },
  react: { key: string, id: string, emoji: x => ["👍", "❤️", "😂", "🔥", "👏", "😢"].includes(x) },
  chats: { source: string, unread: x => typeof x === "boolean", query, take,
    offset: x => integer(x) && x >= 0 },
  messages: { fileKind: x => ["any","photo","audio","voice","video","sticker","document"].includes(x), key: string, before: cursor, query, take },
  search: { query: string, take },
  status: {},
  send: { key: string, text: s => string(s) && s.length <= 4000, reply: string },
};
const required = {
  command: ["key","request"], capabilities: ["key"], draft: ["key"], saveDraft: ["key","text"],
  enqueue: ["requestId","key","text"], outbox: [], cancelQueued: ["requestId"], resolveQueued: ["requestId","delivered"], changes: [], upload: ["key", "name", "base64"], avatar: ["key"], download: ["key", "id"], markRead: ["key", "lastId"], react: ["key", "id", "emoji"], chats: [], messages: ["key"], search: ["query"], status: [], send: ["key", "text"] };

function validate(op, input) {
  if (!Object.hasOwn(schemas, op)) throw new PingVelaError("NOT_FOUND", 404);
  const schema = schemas[op];
  if (!object(input) || !required[op].every(k => Object.hasOwn(input, k)) ||
      !Object.entries(input).every(([k, v]) => Object.hasOwn(schema, k) && schema[k](v)))
    throw new PingVelaError("INVALID_INPUT", 400);
}

function message({ k, id, t, author, body }) {
  return { key: k, id, time: t, author, body };
}

export function localTransport(core, { allowSend = false } = {}) {
  return async (op, input, signal) => {
    validate(op, input);
    if (["send", "react", "markRead", "upload", "saveDraft", "command", "enqueue", "cancelQueued", "resolveQueued"].includes(op) && (allowSend !== true || core.readOnly))
      throw new PingVelaError("READ_ONLY", 403);
    try {
      switch (op) {
        case "capabilities": return allowSend === true ? core.capabilities(input.key) : [];
        case "command": {
          const request = command.parse(input.request);
          if (!core.capabilities(input.key).includes(request.op)) throw new PingVelaError("UNSUPPORTED", 422);
          return request.op === "sendAlbum" ? await album(core, input.key, request.files)
            : await core.command(input.key, request);
        }
        case "draft":
        case "saveDraft": {
          if (!core.chats({onlyKey:input.key,take:1}).length) throw new PingVelaError("UNKNOWN_CHAT",404);
          const db = core.store.db;
          if (op === "saveDraft") {
            if (input.text) db.prepare("insert or replace into drafts values(?,?)").run(input.key,input.text);
            else db.prepare("delete from drafts where k=?").run(input.key);
          }
          return { text: db.prepare("select body from drafts where k=?").get(input.key)?.body ?? "" };
        }
        case "enqueue":
        case "outbox":
        case "cancelQueued":
        case "resolveQueued": {
          if (!core.outbox) throw new PingVelaError("QUEUE_DISABLED",403);
          if (op === "outbox") return core.outbox.list();
          if (op === "cancelQueued") return core.outbox.cancel(input.requestId);
          if (op === "resolveQueued") return core.outbox.resolve(input.requestId,input.delivered);
          if (!core.chats({onlyKey:input.key,take:1}).length ||
              (input.reply && !core.store.all("select 1 from msgs where k=? and id=?",input.key,input.reply).length))
            throw new PingVelaError("INVALID_TARGET",400);
          return core.outbox.enqueue(input);
        }
        case "changes": return await changes(core, input, signal);
        case "chats":
          return core.chats(input).map(c => ({
            key: c.k, source: c.s, account: c.a, id: c.id, title: c.title,
            nickname: c.nickname, unread: c.n, hasGap: !!c.gap,
            lastId: c.lastId, lastTime: c.lastTime, preview: c.preview,
          }));
        case "messages":
          return core.messages(input.key, input).map(m => ({
            ...message(m), cursor: { t: m.t, row: m.row }, files: m.files,
            reply: m.reply, reactions: m.reactions, ...(m.quote && { quote: m.quote }),
          }));
        case "search":
          return core.search(input.query, input).map(m => ({
            ...message(m), source: m.s, account: m.a, title: m.title,
          }));
        case "status":
          return core.status().map(s => ({ source: s.s, label: s.label, time: s.t }));
        case "avatar":
        case "download": {
          const bytes = await media(core,op,input);
          return { base64: Buffer.from(bytes).toString("base64") };
        }
        case "upload":
          return await upload(core, input);
        case "markRead":
          return await core.manage("markRead", { k: input.key, lastId: input.lastId, remote: input.remote });
        case "react": {
          const { note } = await core.action("react", { k: input.key, id: input.id, emoji: input.emoji });
          return { note };
        }
        case "send": {
          const { note, id, receipt } = await core.send({ k: input.key, text: input.text, reply: input.reply });
          return { note, ...(id && {id}), ...(receipt && {receipt}) };
        }
      }
    } catch (error) {
      if (error instanceof PingVelaError) throw error;
      if (["Request ID conflict","Request is not uncertain","Busy"].includes(error.message)) throw new PingVelaError("CONFLICT",409);
      if (error.message === "Unknown request") throw new PingVelaError("UNKNOWN_REQUEST",404);
      if (op === "markRead" && error.message === "Changed chat") throw new PingVelaError("CHANGED_CHAT", 409);
      throw new PingVelaError(op === "send" ? "SEND_FAILED" : "CORE_ERROR", 502);
    }
  };
}

async function body(req) {
  if (req.headers["content-type"]?.split(";")[0].trim().toLowerCase() !== "application/json")
    throw new PingVelaError("JSON_REQUIRED", 415);
  const limit = (req.url.endsWith("/upload") || req.url.endsWith("/command")) ? uploadLimit : 65536;
  const chunks = [];
  let size = 0;
  for await (const chunk of req.iterator({ destroyOnReturn: false })) {
    size += chunk.length;
    if (size > limit) throw new PingVelaError("TOO_LARGE", 413);
    chunks.push(chunk);
  }
  try {
    return JSON.parse(Buffer.concat(chunks).toString());
  } catch {
    throw new PingVelaError("INVALID_JSON", 400);
  }
}

export function createGateway(core, { token, allowSend = false } = {}) {
  const request = localTransport(core, { allowSend });
  return protectedServer(token, async (req, res) => {
    const route = /^\/v1\/([a-zA-Z]+)$/.exec(req.url);
    if (!route || !Object.hasOwn(schemas, route[1])) throw new PingVelaError("NOT_FOUND", 404);
    const input = await body(req);
    const data = await watchRequest(res, signal => request(route[1], input, signal));
    res.end(JSON.stringify({ data }));
  });
}

export function protectedServer(token, handler, identify) {
  if (typeof token !== "string" || !/^[A-Za-z0-9._~-]{32,256}$/.test(token))
    throw new TypeError("Expected a random 32–256 character URL-safe token");
  const expected = Buffer.from("Bearer " + token);
  return createServer({ requestTimeout: 15000 }, async (req, res) => {
    res.setHeader("Content-Type", "application/json; charset=utf-8");
    res.setHeader("Cache-Control", "no-store");
    try {
      const actual = Buffer.from(req.headers.authorization ?? "");
      let device;
      if (actual.length !== expected.length || !timingSafeEqual(actual, expected)) {
        const match = /^Bearer ([\w-]{43})$/.exec(req.headers.authorization ?? "");
        device = match && identify?.(match[1]);
        if (!device) throw new PingVelaError("UNAUTHORIZED", 401);
      }
      if (req.method !== "POST") throw new PingVelaError("POST_REQUIRED", 405);
      await handler(req, res, body, device);
    } catch (error) {
      if (res.headersSent) return res.destroy();
      const known = error instanceof PingVelaError;
      if (!req.complete) res.setHeader("Connection", "close");
      res.statusCode = known ? error.status : 500;
      res.end(JSON.stringify({ error: known ? error.code : "INTERNAL_ERROR" }));
    }
  });
}
