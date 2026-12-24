import assert from "node:assert/strict";
import { randomBytes } from "node:crypto";
import { mkdtempSync, readFileSync, rmSync, writeFileSync, readdirSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import openStore from "../tricore/store.cjs";
import { exportHistoryFile, restoreHistoryFile, protectFile, unprotectFile } from "./file-backup.mjs";

function fixture(t) {
  const dir = mkdtempSync(join(tmpdir(),"pv-backup-"));
  const create = name => openStore("live", false, join(dir,name), {key:randomBytes(32)});
  const origin = create("origin"), target = create("target");
  t.after(() => {
    origin.db.close();
    target.db.close();
    rmSync(dir,{recursive:true,force:true});
  });
  const options = {source:"MAX",account:"abc",key:randomBytes(32)};
  const file = join(dir,"history.pvb");
  for (const [id,account] of [["123","abc"],["234","abc"],["345","other"]]) {
    const k = origin.chat("MAX",account,id,"private header",1);
    origin.msg(k,"1",42,"Ada","private body",{reply:"8"});
    origin.reaction(k,"1","Bob","👍",55);
    origin.run("insert into drafts values(?,?)",k,"private draft");
    origin.run("insert into media_cache values(?,?,?,?)",k,"1",0,Buffer.from("private media "+id));
    if (id==="234") origin.run("insert into removed_chats values(?,?,1)",k,44);
  }
  return {dir,origin,target,options,file};
}

test("encrypted file backup transfers only visible media, drafts and history to a new key", t => {
  const {dir,origin,target,options,file} = fixture(t);
  const counts = {chats:1,messages:1,media:1};
  assert.deepEqual(exportHistoryFile(origin,file,options),counts);
  const archive = readFileSync(file);
  assert(!archive.includes("SQLite format 3") && !archive.includes("private"));
  assert.throws(()=>exportHistoryFile(origin,file,options),/EEXIST/);
  assert.deepEqual(readFileSync(file),archive);
  assert(!readdirSync(dir).some(f=>f.startsWith(".pv-")));
  assert.deepEqual(restoreHistoryFile(target,file,options),counts);
  assert.equal(target.all("select data from media_cache")[0].data.toString(),"private media 123");
  assert.equal(target.all("select body from drafts")[0].body,"private draft");
  assert.equal(target.all("select allowed from chats")[0].allowed,0);
  assert.equal(target.all("select emoji from reactions")[0].emoji,"👍");
  assert.throws(()=>restoreHistoryFile(target,file,options),/in use/);
});

test("wrong key, wrong scope, damaged or truncated file cannot publish partial rows", t => {
  const {origin,target,options,file} = fixture(t);
  origin.activateMax(null);
  exportHistoryFile(origin,file,options);
  assert.throws(()=>restoreHistoryFile(target,file,{...options,key:randomBytes(32)}));
  assert.throws(()=>restoreHistoryFile(target,file,{...options,account:"other"}),/mismatch/);
  const bytes = readFileSync(file);
  writeFileSync(file,bytes.subarray(0,bytes.length-4096));
  assert.throws(()=>restoreHistoryFile(target,file,options));
  bytes[bytes.length-50] ^= 1;
  writeFileSync(file,bytes);
  assert.throws(()=>restoreHistoryFile(target,file,options));
  for (const table of ["msgs","chats","drafts","media_cache"]) assert.deepEqual(target.all("select * from "+table),[]);
});

test("protect legacy files in bounded chunks without overwriting the original", t => {
  const {dir,file,options} = fixture(t);
  const old = join(dir,"old"), restored = join(dir,"new");
  const payload = randomBytes(2*1024*1024+777);
  writeFileSync(old,payload);
  protectFile(old,file,options.key);
  assert(!readFileSync(file).includes(payload.subarray(0,128)));
  assert.throws(()=>unprotectFile(file,restored,randomBytes(32)));
  assert.throws(()=>unprotectFile(file,old,options.key),/EEXIST/);
  unprotectFile(file,restored,options.key);
  assert.deepEqual(readFileSync(restored),payload);
  assert.deepEqual(readFileSync(old),payload);
});
