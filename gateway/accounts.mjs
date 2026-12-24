import { proposals, decide } from "./proposals.mjs";
import { watchRequest } from "./changes.mjs";
import { PingVelaError } from "@pingvela/sdk";
import { z } from "zod";
import { localTransport, protectedServer } from "./index.mjs";

const person = z.strictObject({
  id: z.uuid().optional(), name: z.string().trim().min(1).max(200),
  channels: z.array(z.strictObject({ account:z.uuid(), key:z.string().min(1).max(512) })).min(1).max(32),
});
const page = z.strictObject({id:z.uuid(),take:z.int().min(1).max(250).default(60),
  before:z.strictObject({t:z.int(),row:z.int(),channel:z.int().min(0).max(31)}).optional()});
const empty = z.strictObject({});
const create = z.strictObject({ source: z.enum(["Telegram", "WhatsApp", "MAX"]) });
const auth = z.strictObject({
  op: z.enum(["begin", "poll", "answer", "forget"]),
  fields: z.strictObject({
    apiId: z.string().regex(/^[1-9]\d{0,9}$/).optional(),
    apiHash: z.string().regex(/^[a-f0-9]{32}$/i).optional(),
    method: z.literal("qr").optional(),
    value: z.string().min(1).max(4096).optional(),
    password: z.string().min(1).max(4096).optional(),
    step: z.string().max(128).optional(),
  }).default({}),
});

function parse(schema, value) {
  const result = schema.safeParse(value);
  if (!result.success) throw new PingVelaError("INVALID_INPUT", 400);
  return result.data;
}

// A slot is locked while changing authentication or deleting the database.
// Keep normal reads independent from long-running sends.
const locks = new WeakMap();
export function accountTransport(runtime, { allowSend = false } = {}) {
  if (!locks.has(runtime)) locks.set(runtime, { exclusive: new Set(), active: new Map() });
  const { exclusive, active } = locks.get(runtime);
  return async (op, input, id, signal) => {
    if (!id && op === "devices") {
      parse(empty,input);
      return runtime.devices.list();
    }
    if (!id && op === "issueDevice") {
      const grant = parse(z.strictObject({name:z.string().trim().min(1).max(100),account:z.uuid(),
        writable:z.boolean().default(false),expires:z.int().min(Date.now()+1000).max(Date.now()+90*86400000)}),input);
      if (allowSend !== true) throw new PingVelaError("READ_ONLY",403);
      if (!runtime.get(grant.account)) throw new PingVelaError("ACCOUNT_NOT_FOUND",404);
      return runtime.devices.issue(grant);
    }
    if (!id && op === "revokeDevice") {
      runtime.devices.revoke(parse(z.strictObject({id:z.uuid()}),input).id);
      return {ok:true};
    }
    if (!id && ["savePerson","removePerson","decide"].includes(op) && allowSend !== true)
      throw new PingVelaError("READ_ONLY",403);
    if (!id && op === "proposals") {
      parse(empty,input);
      return proposals(runtime);
    }
    if (!id && op === "decide") {
      const decision = parse(z.strictObject({id:z.uuid(),approve:z.boolean()}),input);
      return decide(runtime,decision.id,decision.approve,accountTransport(runtime,{allowSend}));
    }
    if (!id && op === "people") {
      parse(empty,input);
      return runtime.people.list();
    }
    if (!id && op === "removePerson") {
      runtime.people.remove(parse(z.strictObject({id:z.uuid()}),input).id);
      return {ok:true};
    }
    if (!id && op === "savePerson") {
      const value = parse(person,input);
      for (const {account,key} of value.channels) {
        if (exclusive.has(account) || !runtime.get(account)?.chats({onlyKey:key,take:1}).length)
          throw new PingVelaError("UNKNOWN_CHAT",404);
      }
      try { return runtime.people.save(value); }
      catch { throw new PingVelaError("CONTACT_CONFLICT",409); }
    }
    if (!id && op === "timeline") {
      const {id:personId,take,before} = parse(page,input);
      const entry = runtime.people.get(personId);
      if (!entry) throw new PingVelaError("UNKNOWN_PERSON",404);
      const pages = await Promise.all(entry.channels.map(async ({account,key},channel)=>{
        if (exclusive.has(account)) throw new PingVelaError("BUSY",409);
        const core = runtime.get(account);
        if (!core?.chats({onlyKey:key,take:1}).length) return [];
        // Sort by timestamp descending, channel ascending, then SQLite row descending.
        const cursor = before && { t:before.t, row:channel < before.channel ? Number.MIN_SAFE_INTEGER :
          channel > before.channel ? Number.MAX_SAFE_INTEGER : before.row };
        const items = await localTransport(core)("messages",{key,take,...(cursor && {before:cursor})});
        return items.map(m=>({...m,account,channel}));
      }));
      return pages.flat().sort((a,b)=>b.time-a.time || a.channel-b.channel || b.cursor.row-a.cursor.row).slice(0,take);
    }
    if (!id && op === "list") {
      parse(empty, input);
      return runtime.list();
    }
    if (!id && op === "create") {
      const { source } = parse(create, input);
      return runtime.create(source);
    }
    if (!id || !runtime.get(id)) throw new PingVelaError("ACCOUNT_NOT_FOUND", 404);
    const changing = op === "auth" || op === "remove";
    if (exclusive.has(id) || (changing && active.has(id))) throw new PingVelaError("BUSY", 409);
    if (op === "changes") return localTransport(runtime.get(id))(op, input, signal);
    if (changing) exclusive.add(id);
    active.set(id, (active.get(id) ?? 0) + 1);
    try {
      if (op === "remove") {
        parse(empty, input);
        await runtime.remove(id);
        return { ok: true };
      }
      if (op === "auth") {
        const { op: action, fields } = parse(auth, input);
        if (action === "answer") {
          const source = runtime.list().find(slot => slot.id === id)?.source;
          const valid = source === "MAX" ? fields.password : source === "Telegram" &&
            (fields.value || fields.method || (fields.apiId && fields.apiHash && Number(fields.apiId) <= 2147483647));
          if (!valid) throw new PingVelaError("INVALID_INPUT", 400);
        }
        return await runtime.auth(id, action, fields);
      }
      return await localTransport(runtime.get(id), { allowSend })(op, input);
    } finally {
      if (changing) exclusive.delete(id);
      const n = active.get(id) - 1;
      if (n) active.set(id, n);
      else active.delete(id);
    }
  };
}

export function createAccountGateway(runtime, { token, allowSend = false } = {}) {
  const request = accountTransport(runtime, { allowSend });
  return protectedServer(token, async (req, res, body, device) => {
    const route = /^\/v1\/accounts\/(?:([a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12})\/([a-zA-Z]+)|(list|create|devices|issueDevice|revokeDevice|people|savePerson|removePerson|timeline|proposals|decide))$/.exec(req.url);
    if (!route) throw new PingVelaError("NOT_FOUND", 404);
    const input = await body(req);
    const op = route[2] ?? route[3];
    if (device) {
      const read = ["chats","messages","search","status","avatar","download","changes","capabilities"];
      const write = ["send","react","upload","markRead"];
      if (!runtime.devices.list().some(item=>item.id===device.id) || route[1] !== device.account ||
          !(read.includes(op) || (device.writable && write.includes(op))))
        throw new PingVelaError("FORBIDDEN",403);
      if (op === "capabilities") return res.end(JSON.stringify({data:[]}));
    }
    const data = await watchRequest(res, signal => request(op, input, route[1], signal));
    res.end(JSON.stringify({ data }));
  }, token=>runtime.devices?.resolve(token));
}
