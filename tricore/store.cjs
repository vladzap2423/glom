const { DatabaseSync } = require("node:sqlite"),
  fs = require("fs"),
  path = require("path");
function defaultDir() {
  const home = require("node:os").homedir();
  // Preserve existing Windows profiles.
  if (process.env.LOCALAPPDATA)
    return path.join(process.env.LOCALAPPDATA, "TriChata");
  if (process.platform === "win32")
    return path.join(home, "AppData", "Local", "TriChata");
  const mac = process.platform === "darwin";
  const base = mac ? path.join(home, "Library", "Application Support")
    : process.env.XDG_DATA_HOME || path.join(home, ".local", "share");
  const legacy = path.join(base, mac ? "PingVela" : "pingvela");
  return fs.existsSync(legacy) ? legacy : path.join(base, mac ? "Glom" : "glom");
}
module.exports = function (
  mode,
  readOnly = false,
  dir = defaultDir(),
  encryption,
) {
  if (!["demo", "live"].includes(mode)) throw Error("Invalid mode");
  const fixture = process.env.NODE_TEST_CONTEXT && encryption?.plaintextFixture === true;
  if (mode === "live" && !readOnly && !fixture && !encryption?.key)
    throw Error("A history key is required for a live store");
  if (!readOnly) fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
  const file = path.join(dir, mode + ".sqlite");
  const db = encryption && !fixture
    ? require("./encrypted.cjs")(file, encryption.key, "history", encryption.migrate, readOnly)
    : new DatabaseSync(file, { readOnly });
  db.exec("pragma busy_timeout=3000");
  if (!readOnly)
    db.exec(`pragma journal_mode=WAL;
create table if not exists chats(k text primary key,s,a,id,title,n,allowed default 0,gap default 0);
create table if not exists web_previews(k text primary key,preview text,clock text,stamp integer);
create table if not exists inactive_max(k text primary key,s,a,id,title,n,allowed default 0,gap default 0);
create table if not exists removed_chats(k text primary key,cutoff integer not null,hidden integer not null);
create table if not exists read_marks(k text primary key,stamp integer not null);
create table if not exists msgs(k,id,t,author,body,primary key(k,id));
create trigger if not exists apply_read_mark after update of n on chats when new.n>0 and exists(select 1 from read_marks where k=new.k and stamp>=0)
begin update chats set n=0 where k=new.k; end;
create trigger if not exists reveal_chat after insert on msgs begin
update removed_chats set hidden=0 where k=new.k and hidden=1 and new.t>cutoff;
update read_marks set stamp=-1 where k=new.k and stamp<=new.t and new.author<>'Вы';
update chats set n=case when new.author='Вы' then n else max(1,coalesce(n,0)) end where k=new.k and exists(select 1 from read_marks where k=new.k and stamp<=new.t);
delete from read_marks where k=new.k and stamp=-1;
end;
create table if not exists drafts(k text primary key references chats(k) on delete cascade, body text not null);
create table if not exists local_names(k text primary key,name text not null);

create index if not exists times on msgs(k,t);
create table if not exists details(k text,id text,meta text,primary key(k,id));
create table if not exists reactions(k text,id text,actor text,emoji text,stamp integer,primary key(k,id,actor));
create table if not exists deleted_messages(k text,id text,primary key(k,id));
create trigger if not exists ignore_deleted_message before insert on msgs
  when exists(select 1 from deleted_messages where k=new.k and id=new.id)
  begin select raise(ignore); end;
create trigger if not exists ignore_deleted_details before insert on details
  when exists(select 1 from deleted_messages where k=new.k and id=new.id)
  begin select raise(ignore); end;
create trigger if not exists ignore_deleted_reactions before insert on reactions
  when exists(select 1 from deleted_messages where k=new.k and id=new.id)
  begin select raise(ignore); end;
create table if not exists checkpoints(k text primary key,head text);
create table if not exists status(s primary key,label,t);`);
  if (!readOnly && encryption?.key && !fixture)
    db.exec(`
      create table if not exists media_cache(
        chat text not null,
        message text not null,
        attachment integer not null check(attachment between -20 and 19),
        data blob not null check(typeof(data)='blob' and length(data) between 1 and 25165824),
        primary key(chat,message,attachment),
        foreign key(chat,message) references msgs(k,id) on delete cascade
      );
      create trigger if not exists invalidate_media_after_message_delete after delete on msgs
      begin delete from media_cache where chat=old.k and message=old.id; end;
      create trigger if not exists invalidate_media_after_message_edit after update on msgs
        when old.t is not new.t or old.author is not new.author or old.body is not new.body
      begin delete from media_cache where chat=old.k and message=old.id; end;
      create trigger if not exists invalidate_media_after_details_edit after update of meta on details
        when old.meta is not new.meta
      begin delete from media_cache where chat=old.k and message=old.id; end;
      create trigger if not exists invalidate_media_after_details_delete after delete on details
      begin delete from media_cache where chat=old.k and message=old.id; end;
      create trigger if not exists invalidate_media_after_details_insert after insert on details
      begin delete from media_cache where chat=new.k and message=new.id; end;
    `);
  const all = (sql, ...p) => db.prepare(sql).all(...p),
    run = (sql, ...p) => db.prepare(sql).run(...p);
  // Keep the account-keyed history offline, outside all active chat joins.
  function activateMax(account) {
    if (account !== null && (typeof account !== "string" || !account.trim()))
      throw Error("Invalid MAX account");
    db.exec("begin immediate");
    try {
      // Adapters start before the bot service upgrades its old deletion trigger.
      if (
        all(
          "select 1 from sqlite_master where type='trigger' and name='bot_exclude_removed' and instr(sql,'inactive_max')=0",
        ).length
      )
        db.exec(`drop trigger bot_exclude_removed;
          create trigger bot_exclude_removed after delete on chats
          when not exists(select 1 from inactive_max where k=old.k) begin
          insert or replace into bot_overrides(client,k,mode) select id,old.k,'off' from bot_clients;
          end;`);
      run(
        "insert or replace into inactive_max select * from chats where s='MAX' and a is not ?",
        account,
      );
      run("delete from chats where s='MAX' and a is not ?", account);
      if (account) {
        run("insert into chats select * from inactive_max where a=?", account);
        if (
          all("select 1 from sqlite_master where name='bot_overrides'").length
        )
          run(
            `insert or ignore into bot_grants(client,k,mode,since,ref)
            select o.client,o.k,o.mode,coalesce((select seq from sqlite_sequence where name='bot_events'),0),lower(hex(randomblob(16)))
            from bot_overrides o join inactive_max i using(k) join bot_clients b on b.id=o.client
            where i.a=? and o.mode<>'off' and not exists(select 1 from removed_chats r where r.k=i.k and hidden=1)`,
            account,
          );
        run("delete from inactive_max where a=?", account);
      } else run("update status set t=null where s='MAX'");
      db.exec("commit");
    } catch (e) {
      db.exec("rollback");
      throw e;
    }
  }
  function chat(s, a, id, title, n) {
    if (![s, a, id].every((x) => typeof x === "string" && x.trim()))
      throw Error("Invalid chat key");
    let k = JSON.stringify([s, a, id]);
    run(
      "insert into chats(k,s,a,id,title,n) values(?,?,?,?,?,?) on conflict(k) do update set title=excluded.title,n=excluded.n",
      k,
      s,
      a,
      id,
      title,
      n ?? null,
    );
    return k;
  }
  function removeMessages(k, ids) {
    db.exec("begin immediate");
    try {
      for (const id of ids) {
        run("insert or ignore into deleted_messages values(?,?)", k, id);
        run("delete from msgs where k=? and id=?", k, id);
        run("delete from details where k=? and id=?", k, id);
        run("delete from reactions where k=? and id=?", k, id);
      }
      db.exec("commit");
    } catch (error) {
      db.exec("rollback");
      throw error;
    }
  }
  function msg(k, id, t, author, body, meta) {
    if (!Number.isSafeInteger(t) || typeof id !== "string" || !id)
      throw Error("Invalid message");
    if (all("select 1 from removed_chats where k=? and cutoff>=?", k, t).length)
      return;
    run(
      "insert into msgs values(?,?,?,?,?) on conflict(k,id) do update set t=excluded.t,author=excluded.author,body=excluded.body",
      k,
      id,
      t,
      author,
      body,
    );
    if (meta) {
      const clean = require("./content.cjs").sanitize(meta);
      if (
        clean.files.length ||
        clean.reactions.length ||
        clean.reply ||
        clean.forward ||
        clean.card
      )
        run(
          "insert into details values(?,?,?) on conflict(k,id) do update set meta=excluded.meta",
          k,
          id,
          JSON.stringify(clean),
        );
      else run("delete from details where k=? and id=?", k, id);
    }
  }
  function reaction(k, id, actor, emoji, t) {
    if (
      !id ||
      !actor ||
      typeof emoji !== "string" ||
      emoji.length > 24 ||
      !Number.isSafeInteger(t)
    )
      return;
    if (
      all("select 1 from removed_chats where k=?", k).length &&
      !all("select 1 from msgs where k=? and id=?", k, id).length
    )
      return;
    run(
      "insert into reactions values(?,?,?,?,?) on conflict(k,id,actor) do update set emoji=excluded.emoji,stamp=excluded.stamp where excluded.stamp>=reactions.stamp",
      k,
      id,
      actor,
      emoji,
      t,
    );
  }
  function status(s, label, t = null) {
    run(
      "insert into status values(?,?,?) on conflict(s) do update set label=excluded.label,t=coalesce(excluded.t,status.t)",
      s,
      label,
      t,
    );
  }
  if (mode === "demo" && !readOnly) {
    let base = all("select max(t) t from status")[0].t || Date.now();
    [
      "Анна Орлова",
      "Велоклуб",
      "Семья",
      "Анна Орлова",
      "Мастерская",
      "Кирилл",
    ].forEach((name, i) => {
      let s = ["Telegram", "MAX", "WhatsApp"][i % 3],
        k = chat(
          s,
          "Личный " + (i < 3 ? 1 : 2),
          "42",
          name,
          [2, 0, 1, 0, 3, 0][i],
        );
      [
        [
          "Привет! В субботу свободен?",
          "Да, после обеда",
          "Забронировала столик на террасе",
          "Встречаемся в пять у фонтана 🌿",
        ],
        ["Маршрут готов", "Стартуем от парка в 9:00"],
        ["Кто купит хлеб?", "Я зайду в пекарню"],
        ["Как поездка?", "Уже в Казани!"],
        ["Макеты готовы", "Завтра отправлю обложку"],
        ["Нашёл билеты", "Берём вечерний поезд?"],
      ][i]
        .reverse()
        .forEach((b, j) =>
          msg(
            k,
            String(j),
            base - i * 3600000 - j * 120000,
            j === 2 ? "Вы" : name,
            b,
          ),
        );
      status(
        s,
        s === "MAX" ? "Нет связи" : "На связи",
        base - (s === "MAX" ? 600000 : 0),
      );
    });
  }
  return { encrypted: !!encryption?.key, db, all, run, activateMax, chat, msg, removeMessages, status, mode, reaction, dir };
};
