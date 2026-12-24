// SQLite's trigram index narrows substring candidates. Keep the existing Unicode
// substring check for exact results and short queries.
module.exports = function enableSearch(store) {
  const { db } = store;
  db.exec("begin immediate");
  try {
    if (!db.prepare("select 1 from sqlite_schema where name='pv_search'").get()) {
      db.exec(`
        create virtual table pv_search using fts5(body,content='msgs',content_rowid='rowid',tokenize='trigram');
        create trigger pv_search_insert after insert on msgs begin
          insert into pv_search(rowid,body) values(new.rowid,new.body);
        end;
        create trigger pv_search_delete after delete on msgs begin
          insert into pv_search(pv_search,rowid,body) values('delete',old.rowid,old.body);
        end;
        create trigger pv_search_update after update of body on msgs when old.body is not new.body begin
          insert into pv_search(pv_search,rowid,body) values('delete',old.rowid,old.body);
          insert into pv_search(rowid,body) values(new.rowid,new.body);
        end;
        insert into pv_search(pv_search) values('rebuild');
      `);
    }
    db.exec("commit");
  } catch (error) {
    db.exec("rollback");
    throw error;
  }
};
