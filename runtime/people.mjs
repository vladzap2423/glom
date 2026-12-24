import { randomUUID } from "node:crypto";

// Links are explicit. Matching phone numbers, names and photos never merge identities.
export function addressBook(db) {
  db.exec(`
    create table if not exists people(id text primary key, name text not null);
    create table if not exists channels(
      person text not null, account text not null, chat text not null,
      primary key(account,chat));
    create index if not exists by_person on channels(person);
    create trigger if not exists unlink_removed after delete on slots begin
      delete from channels where account=old.id;
    end;
    create trigger if not exists unlink_forgotten after update of state on slots
      when new.state='forgetting' begin delete from channels where account=new.id; end;
    create trigger if not exists cleanup_empty after delete on channels begin
      delete from people where id=old.person and not exists(select 1 from channels where person=old.person);
    end;
  `);
  const unlink = id => db.prepare("delete from channels where person=?").run(id);
  const get = id => {
    const row = db.prepare("select id,name from people where id=?").get(id);
    return row && { ...row, channels: db.prepare("select account,chat as key from channels where person=? order by rowid").all(id).map(c=>({...c})) };
  };
  return {
    get,
    list: () => db.prepare("select id from people order by name,id").all().map(row=>get(row.id)),
    remove: unlink,
    save({id,name,channels}) {
      if (id && !get(id)) throw Error("Unknown person");
      id ??= randomUUID();
      db.exec("begin immediate");
      try {
        unlink(id);
        db.prepare("insert into people values (?,?)").run(id,name);
        const insert = db.prepare("insert into channels values (?,?,?)");
        for (const {account,key} of channels) insert.run(id,account,key);
        db.exec("commit");
      } catch (error) {
        db.exec("rollback");
        throw error;
      }
      return get(id);
    },
  };
}
