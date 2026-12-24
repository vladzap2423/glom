import { randomBytes, randomUUID, createHash } from "node:crypto";

const digest = token => createHash("sha256").update(token).digest();
export function deviceRegistry(db) {
  db.exec(`
    create table if not exists devices(
      id text primary key, name text not null, account text not null,
      digest blob unique not null, writable integer not null, expires integer not null);
    create trigger if not exists revoke_device after update of state on slots
      when new.state!='active' begin delete from devices where account=new.id; end;
  `);
  const select = "select id,name,account,writable,expires from devices where expires>?";
  const device = row => row && {...row,writable:!!row.writable};
  return {
    list() { return db.prepare(select).all(Date.now()).map(device); },
    issue({name,account,writable,expires}) {
      const token = randomBytes(32).toString("base64url");
      const id = randomUUID();
      db.prepare("delete from devices where expires<=?").run(Date.now());
      db.prepare("insert into devices values(?,?,?,?,?,?)").run(id,name,account,digest(token),+writable,expires);
      return {id,name,account,writable,expires,token};
    },
    resolve(token) {
      if (!/^[\w-]{43}$/.test(token)) return;
      return device(db.prepare(select+" and digest=?").get(Date.now(),digest(token)));
    },
    revoke(id) { db.prepare("delete from devices where id=?").run(id); },
  };
}
