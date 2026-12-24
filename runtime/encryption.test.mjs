import test from "node:test";
import assert from "node:assert/strict";
import {createHmac,randomBytes,randomUUID} from "node:crypto";
import {mkdtempSync,rmSync,readFileSync,readdirSync} from "node:fs";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {DatabaseSync} from "node:sqlite";
import {createHost} from "./host.mjs";
import tricore from "../tricore/index.cjs";
import enableSearch from "../tricore/search-index.cjs";
import vault from "../tricore/vault.cjs";

test("upgrade plain WAL history and registry only after verifying key, encrypt index, queue, contacts, drafts and session metadata",async t=>{
 const dir=mkdtempSync(join(tmpdir(),"pv-upgrade-"));
 const masterKey=randomBytes(32), id=randomUUID(), slot=join(dir,id);
 const registry=join(dir,"registry.sqlite"), file=join(slot,"live.sqlite");
 const legacy=new DatabaseSync(registry);
 legacy.exec("create table slots(id text primary key,source text,state text); create table metadata(name text primary key,value blob)");
 legacy.prepare("insert into metadata values('key',?)").run(createHmac("sha256",masterKey).update("pingvela runtime key check v1").digest());
 legacy.prepare("insert into slots values(?,'Telegram','active')").run(id);legacy.close();
 assert.throws(()=>tricore.openStore("live",false,slot),/history key/);
 const store=tricore.openStore("live", false, slot, { plaintextFixture: true });
 enableSearch(store);
 const secret="СекретноеСообщение"+randomUUID();
 const k=store.chat("Telegram","123","456",secret);
 store.msg(k,"1",42,"Иван",secret);
 store.db.close();
 const noop=()=>({close(){}});
 let host;
 t.after(async()=>{await host?.close();rmSync(dir,{recursive:true,force:true})});
 const old=readFileSync(file);
 await assert.rejects(createHost({dir,masterKey:randomBytes(32)},noop),/Invalid runtime/);
 assert.deepEqual(readFileSync(file),old);
 host=await createHost({dir,masterKey},noop);
 const core=host.get(id);
 assert.throws(()=>core.backup(dir),/exportHistory/);
 assert.equal(core.search("секретное")[0].body,secret);
 core.store.run("insert into drafts values(?,?)",k,secret);
 core.outbox.enqueue({key:k,requestId:"req",text:secret});
 host.people.save({name:secret,channels:[{account:id,key:k}]});
 const safe={encryptString:s=>Buffer.from(s),decryptString:x=>x.toString()};
 const key=createHmac("sha256",masterKey).update("slot:"+id).digest();
 const v=vault(slot,safe,key);v.run("Telegram","write",[["telegram",secret]]);
 function inspect(){
   for(const path of [dir,slot])for(const name of readdirSync(path)){
    if(!name.includes(".sqlite")||name.startsWith("runtime-lock"))continue;
    const bytes=readFileSync(join(path,name));
    assert.equal(bytes.includes(Buffer.from(secret)),false,name);
    assert.equal(bytes.includes(Buffer.from(secret.toLowerCase())),false,name);
    assert.equal(bytes.includes(Buffer.from("SQLite format 3")),false,name);
   }
 }
 inspect();v.close();await host.close();inspect();
 await assert.rejects(createHost({dir,masterKey:randomBytes(32)},noop),/Invalid runtime/);
 host=await createHost({dir,masterKey},noop);
 assert.equal(host.get(id).outbox.list()[0].text,secret);
 assert.equal(host.people.list()[0].name,secret);
 assert.equal(host.get(id).messages(k)[0].body,secret);
 await host.auth(id,"forget");
 assert.deepEqual(host.get(id).search("секретное"),[]);
});
