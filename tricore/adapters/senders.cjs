// Names can arrive after history. Index by provider, account and participant,
// never by the old display name (different people may have the same name).
module.exports = function senders(d, source, account) {
  d.db.exec(`
    create table if not exists message_senders(k text,id text,s text,a text,peer text,primary key(k,id));
    create index if not exists by_sender on message_senders(s,a,peer);
    create trigger if not exists forget_sender after delete on msgs begin
      delete from message_senders where k=old.k and id=old.id;
    end;
  `);
  const bind = d.db.prepare(`insert or replace into message_senders
    select k,id,?,?,? from msgs where k=? and id=?`);
  const update = d.db.prepare(`update msgs set author=? where (k,id) in
    (select k,id from message_senders where s=? and a=? and peer=?) and author<>?`);
  return {
    link(k, id, peer) { bind.run(source, account, peer, k, id); },
    rename(peer, name) { if (name) update.run(name, source, account, peer, name); },
  };
};
