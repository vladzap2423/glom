import { test } from "node:test";
import assert from "node:assert/strict";
import { DatabaseSync } from "node:sqlite";
import { media } from "./cache.mjs";

test("media coalesces concurrent requests, revalidates writes and isolates profiles",async t=>{
  const db = new DatabaseSync(":memory:");
  t.after(()=>db.close());
  let count = 0;
  const core = {store:{db},action:async()=>Buffer.from([++count])};
  const get = (c=core)=>media(c,"avatar",{key:"same"});
  const [a,b] = await Promise.all([get(),get()]);
  assert.deepEqual(a,b);
  assert.equal((await get())[0],1);
  assert.equal((await get({...core}))[0],2);
  db.exec("create table changes(i); insert into changes values(1)");
  assert.equal((await get())[0],3);
});
