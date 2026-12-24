import test from "node:test";
import assert from "node:assert/strict";
import { EventEmitter } from "node:events";
import { setTimeout as sleep } from "node:timers/promises";
import { DatabaseSync } from "node:sqlite";
import { apnsWake, fcmWake, watchDevice } from "./push.mjs";

test("push transports send only a wake-up hint to fixed provider hosts",async()=>{
  const signal = AbortSignal.timeout(5000);
  await fcmWake({project:"test",registration:"device",accessToken:async()=>"access",fetch:async(url,options)=>{
    assert.equal(url,"https://fcm.googleapis.com/v1/projects/test/messages:send");
    assert.equal(options.redirect,"error");
    assert.deepEqual(JSON.parse(options.body).message.data,{pingvela:"sync"});
    return {ok:true};
  }})(signal);
  let closed = false;
  await apnsWake({topic:"example.app",registration:"a".repeat(64),sandbox:true,providerToken:async()=>"jwt"},origin=>{
    assert.equal(origin,"https://api.sandbox.push.apple.com");
    return Object.assign(new EventEmitter(),{destroy(){closed=true;},request(headers){
      assert.equal(headers["apns-priority"],"5");
      const req = new EventEmitter();
      req.end = data=>{
        assert.deepEqual(JSON.parse(data),{aps:{"content-available":1}});
        req.emit("response",{":status":200});
      };
      return req;
    }});
  })(signal);
  assert.ok(closed);
});

test("one wake per incoming burst, none after device revocation",async t=>{
  const db = new DatabaseSync(":memory:");
  db.exec("create table chats(k);create table msgs(k,author);insert into chats values(1)");
  const core = {store:{db,all:(sql,...args)=>db.prepare(sql).all(...args)}};
  let devices = [{id:"mobile",account:"slot"}], count = 0;
  const close = watchDevice({devices:{list:()=>devices},get:()=>core},
    {deviceId:"mobile",intervalMs:1000,wake:async()=>{count++;}});
  t.after(()=>{close();db.close();});
  db.exec("insert into msgs values(1,'А'),(1,'Б')");
  await sleep(1150);
  assert.equal(count,1);
  devices = [];
  db.exec("insert into msgs values(1,'В')");
  await sleep(1100);
  assert.equal(count,1);
});
