import { randomUUID } from "node:crypto";
import { PingVelaError } from "@pingvela/sdk";

const pending = new WeakMap();
function current(runtime) {
  if (!pending.has(runtime)) pending.set(runtime,new Map());
  const items = pending.get(runtime);
  for (const [id,{data}] of items) {
    if (Date.now() >= data.expires || !runtime.get(data.account)) items.delete(id);
  }
  return items;
}
export function propose(runtime, details, authorize) {
  const items = current(runtime);
  if (items.size >= 100) throw Error("Too many pending proposals");
  const id = randomUUID();
  const expires = Date.now()+300000;
  items.set(id,{data:Object.freeze({...details,id,expires}),authorize});
  return {id,expires,state:"awaiting_owner"};
}
export function proposals(runtime) {
  return Array.from(current(runtime).values(),item=>({...item.data}));
}
export async function decide(runtime,id,approve,send) {
  const items = current(runtime);
  const item = items.get(id);
  if (!item) throw new PingVelaError("UNKNOWN_PROPOSAL",404);
  // Consume before any await, including policy reads. An uncertain send is never retried.
  items.delete(id);
  if (!approve) return {note:"Отклонено"};
  const {account,key,text,reply,expires} = item.data;
  if (!await item.authorize() || Date.now() >= expires) throw new PingVelaError("REVOKED",403);
  return send("send",{key,text,...(reply && {reply})},account);
}
