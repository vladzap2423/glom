import {randomBytes} from "node:crypto";
import enableSearch from "../tricore/search-index.cjs";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { performance } from "node:perf_hooks";
import assert from "node:assert/strict";
import { openStore, TriCore } from "../tricore/index.cjs";
import { localTransport } from "../gateway/index.mjs";
const dir = mkdtempSync(join(tmpdir(),"pv-load-"));
const cores = [];
const timings = {};
async function measure(name,fn) {
  const start = performance.now();
  const result = await fn();
  (timings[name] ??= []).push(performance.now()-start);
  return result;
}
try {
  for (let i=0;i<10;i++) {
    const key = randomBytes(32);
    const path = join(dir,String(i));
    const store = openStore("live",false,path,{key});
    enableSearch(store);
    const keys = Array.from({length:100},(_,j)=>store.chat("Telegram",String(i),String(j),"Группа "+j));
    store.db.exec("begin");
    const insert = store.db.prepare("insert into msgs values(?,?,?,?,?)");
    for (let n=0;n<100000;n++) insert.run(keys[n%100],String(n),1700000000000+n,"Даша",
      n===101 ? "Уникальный результат" : "Проверка синхронизации "+n);
    store.db.exec("commit");
    store.db.close();
    cores.push(new TriCore(openStore("live",false,path,{key})));
  }
  for (const core of cores) {
    const api = localTransport(core);
    const chats = await measure("chatList",()=>api("chats",{}));
    assert.equal(chats.length,100);
    const key = chats[0].key;
    assert.equal((await measure("history",()=>api("messages",{key}))).length,60);
    assert.equal((await measure("search100k",()=>api("search",{query:"уникальный"}))).length,1);
    const {cursor:since} = await api("changes",{});
    const result = await measure("localUpdate",()=>{
      const next = api("changes",{since,waitMs:1500});
      core.store.msg(key,"fresh",1700000100001,"Даша","Обновление");
      return next;
    });
    assert.ok(result.changed);
  }
  for (const values of Object.values(timings)) values.sort((a,b)=>a-b);
  console.log(JSON.stringify({accounts:10,messages:1000000,unit:"ms",node:process.version,
    results:Object.fromEntries(Object.entries(timings).map(([k,v])=>[k,{median:(v[4]+v[5])/2,max:v[9]}]))},null,2));
} finally {
  for (const core of cores) await core.close();
  rmSync(dir,{recursive:true,force:true});
}
