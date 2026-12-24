use rusqlite::{params, Connection, OptionalExtension};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::ffi::{c_char, CStr, CString};
use std::path::Path;
use std::ptr;
use std::sync::Mutex;
use std::time::Duration;

#[derive(Clone, Copy, Deserialize, Serialize)]
struct Cursor {
    t: i64,
    row: i64,
}

#[derive(Deserialize)]
struct MessageInput {
    id: String,
    t: i64,
    author: String,
    body: String,
    #[serde(default)]
    meta: Value,
}

#[derive(Serialize)]
struct Message {
    chat: String,
    id: String,
    #[serde(flatten)]
    cursor: Cursor,
    author: String,
    body: String,
    meta: Value,
}

#[derive(Deserialize)]
#[serde(tag = "op", rename_all = "snake_case")]
enum Request {
    Put {
        chat: String,
        messages: Vec<MessageInput>,
    },
    History {
        chat: String,
        before: Option<Cursor>,
        take: Option<u16>,
    },
    Search {
        chat: Option<String>,
        query: String,
        before: Option<Cursor>,
        take: Option<u16>,
    },
    MarkRead {
        chat: String,
        id: String,
    },
    ReadState {
        chat: String,
    },
}

struct Core {
    db: Connection,
    account: String,
}

pub struct PvCore(Mutex<Core>);

const SCHEMA: &str = "
    CREATE TABLE IF NOT EXISTS messages (
        row INTEGER PRIMARY KEY AUTOINCREMENT,
        account TEXT NOT NULL, chat TEXT NOT NULL, id TEXT NOT NULL,
        t INTEGER NOT NULL, author TEXT NOT NULL, body TEXT NOT NULL, meta TEXT NOT NULL,
        UNIQUE (account, chat, id)
    );
    CREATE INDEX IF NOT EXISTS messages_order ON messages(account, chat, t DESC, row DESC);
    CREATE INDEX IF NOT EXISTS account_order ON messages(account, t DESC, row DESC);
    CREATE VIRTUAL TABLE IF NOT EXISTS message_fts USING fts5(
        body, author, content='messages', content_rowid='row', tokenize='unicode61'
    );
    CREATE TRIGGER IF NOT EXISTS messages_insert AFTER INSERT ON messages BEGIN
        INSERT INTO message_fts(rowid, body, author) VALUES(new.row, new.body, new.author);
    END;
    CREATE TRIGGER IF NOT EXISTS messages_update AFTER UPDATE OF body, author ON messages BEGIN
        INSERT INTO message_fts(message_fts, rowid, body, author)
            VALUES('delete', old.row, old.body, old.author);
        INSERT INTO message_fts(rowid, body, author) VALUES(new.row, new.body, new.author);
    END;
    CREATE TABLE IF NOT EXISTS read_state (
        account TEXT NOT NULL, chat TEXT NOT NULL, t INTEGER NOT NULL, row INTEGER NOT NULL,
        PRIMARY KEY(account, chat)
    );
    PRAGMA user_version=1;
";

impl Core {
    fn open(path: &Path, account: String, key: &[u8; 32]) -> rusqlite::Result<Self> {
        use std::fmt::Write;

        let mut db = Connection::open(path)?;
        db.busy_timeout(Duration::from_secs(5))?;
        let mut raw = String::with_capacity(67);
        raw.push_str("x'");
        for byte in key {
            write!(raw, "{byte:02x}").expect("writing to a String");
        }
        raw.push('\'');
        db.pragma_update(None, "key", raw)?;
        let version: String = db.pragma_query_value(None, "cipher_version", |r| r.get(0))?;
        if version.is_empty() {
            return Err(rusqlite::Error::InvalidQuery);
        }
        db.pragma_update(None, "temp_store", "MEMORY")?;
        let schema_version: i64 = db.pragma_query_value(None, "user_version", |r| r.get(0))?;
        match schema_version {
            0 => {
                let tx = db.transaction_with_behavior(rusqlite::TransactionBehavior::Immediate)?;
                tx.execute_batch(SCHEMA)?;
                tx.commit()?;
            }
            1 => {}
            _ => return Err(rusqlite::Error::InvalidQuery),
        }
        Ok(Self { db, account })
    }

    fn call(&mut self, req: Request) -> rusqlite::Result<Value> {
        match req {
            Request::Put { chat, messages } => {
                validate_id(&chat)?;
                if messages.len() > 1000 {
                    return Err(rusqlite::Error::InvalidQuery);
                }
                let tx = self.db.transaction()?;
                {
                    let mut stmt = tx.prepare_cached(
                        "INSERT INTO messages(account, chat, id, t, author, body, meta)
                         VALUES(?1, ?2, ?3, ?4, ?5, ?6, ?7)
                         ON CONFLICT(account, chat, id) DO UPDATE SET
                         author=excluded.author, body=excluded.body, meta=excluded.meta",
                    )?;
                    for msg in &messages {
                        validate_id(&msg.id)?;
                        stmt.execute(params![
                            self.account,
                            chat,
                            msg.id,
                            msg.t,
                            msg.author,
                            msg.body,
                            msg.meta.to_string()
                        ])?;
                    }
                }
                tx.commit()?;
                Ok(json!({ "written": messages.len() }))
            }
            Request::History { chat, before, take } => self.page(Some(chat), None, before, take),
            Request::Search {
                chat,
                query,
                before,
                take,
            } => {
                let term = query.trim();
                if term.is_empty() || term.len() > 4096 {
                    return Err(rusqlite::Error::InvalidQuery);
                }
                let phrase = format!("\"{}\"", term.replace('"', "\"\""));
                self.page(chat, Some(phrase), before, take)
            }
            Request::MarkRead { chat, id } => {
                validate_id(&chat)?;
                validate_id(&id)?;
                let changed = self.db.execute(
                    "INSERT INTO read_state(account, chat, t, row)
                     SELECT account, chat, t, row FROM messages
                     WHERE account=?1 AND chat=?2 AND id=?3
                     ON CONFLICT(account, chat) DO UPDATE SET t=excluded.t, row=excluded.row
                     WHERE (excluded.t, excluded.row) > (read_state.t, read_state.row)",
                    params![self.account, chat, id],
                )?;
                Ok(json!({ "advanced": changed > 0 }))
            }
            Request::ReadState { chat } => {
                validate_id(&chat)?;
                let cursor = self
                    .db
                    .query_row(
                        "SELECT t, row FROM read_state WHERE account=?1 AND chat=?2",
                        params![self.account, chat],
                        |r| {
                            Ok(Cursor {
                                t: r.get(0)?,
                                row: r.get(1)?,
                            })
                        },
                    )
                    .optional()?;
                Ok(json!({ "cursor": cursor }))
            }
        }
    }

    fn page(
        &self,
        chat: Option<String>,
        phrase: Option<String>,
        before: Option<Cursor>,
        take: Option<u16>,
    ) -> rusqlite::Result<Value> {
        if let Some(chat) = &chat {
            validate_id(chat)?;
        }
        let take = usize::from(take.unwrap_or(50));
        if !(1..=200).contains(&take) || before.is_some_and(|cursor| cursor.row < 1) {
            return Err(rusqlite::Error::InvalidQuery);
        }
        let projection =
            "SELECT m.chat, m.id, m.t, m.row, m.author, m.body, m.meta FROM messages m";
        let mut sql = projection.to_owned();
        if phrase.is_some() {
            sql.push_str(" JOIN message_fts ON message_fts.rowid=m.row");
        }
        sql.push_str(" WHERE m.account=?1");
        if chat.is_some() {
            sql.push_str(" AND m.chat=?2");
        }
        if before.is_some() {
            sql.push_str(" AND (m.t,m.row)<(?3,?4)");
        }
        if phrase.is_some() {
            sql.push_str(" AND message_fts MATCH ?6");
        }
        sql.push_str(" ORDER BY m.t DESC, m.row DESC LIMIT ?5");
        let mut stmt = self.db.prepare_cached(&sql)?;
        let t = before.map(|c| c.t);
        let row = before.map(|c| c.row);
        let fetch = (take + 1) as i64;
        let bind: [&dyn rusqlite::ToSql; 6] = [&self.account, &chat, &t, &row, &fetch, &phrase];
        let parameter_count = stmt.parameter_count();
        let mut rows = stmt
            .query_map(&bind[..parameter_count], |r| {
                let metadata: String = r.get(6)?;
                let meta = serde_json::from_str(&metadata).map_err(|error| {
                    rusqlite::Error::FromSqlConversionFailure(
                        6,
                        rusqlite::types::Type::Text,
                        Box::new(error),
                    )
                })?;
                Ok(Message {
                    chat: r.get(0)?,
                    id: r.get(1)?,
                    cursor: Cursor {
                        t: r.get(2)?,
                        row: r.get(3)?,
                    },
                    author: r.get(4)?,
                    body: r.get(5)?,
                    meta,
                })
            })?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        let next = if rows.len() > take {
            rows.pop();
            rows.last().map(|message| message.cursor)
        } else {
            None
        };
        Ok(json!({ "messages": rows, "next": next }))
    }
}

fn validate_id(id: &str) -> rusqlite::Result<()> {
    if id.is_empty() || id.len() > 4096 || id.contains('\0') {
        return Err(rusqlite::Error::InvalidQuery);
    }
    Ok(())
}

#[no_mangle]
pub extern "C" fn pv_core_abi_version() -> u32 {
    1
}

/// # Safety
/// See the pointer, lifetime and threading contract in pingvela_core.h.
#[no_mangle]
pub unsafe extern "C" fn pv_core_open(
    path: *const c_char,
    account: *const c_char,
    key32: *const u8,
    out: *mut *mut PvCore,
) -> i32 {
    if out.is_null() {
        return 1;
    }
    unsafe { *out = ptr::null_mut() };
    if path.is_null() || account.is_null() || key32.is_null() {
        return 1;
    }
    std::panic::catch_unwind(|| {
        let path = unsafe { CStr::from_ptr(path) }.to_str();
        let account = unsafe { CStr::from_ptr(account) }.to_str();
        let (Ok(path), Ok(account)) = (path, account) else {
            return 1;
        };
        if path.is_empty()
            || path == ":memory:"
            || path.starts_with("file:")
            || validate_id(account).is_err()
        {
            return 1;
        }
        let key = unsafe { &*key32.cast::<[u8; 32]>() };
        match Core::open(Path::new(path), account.to_owned(), key) {
            Ok(core) => {
                unsafe { *out = Box::into_raw(Box::new(PvCore(Mutex::new(core)))) };
                0
            }
            Err(_) => 2,
        }
    })
    .unwrap_or(3)
}

/// # Safety
/// See the pointer, lifetime and threading contract in pingvela_core.h.
#[no_mangle]
pub unsafe extern "C" fn pv_core_call(core: *mut PvCore, request: *const c_char) -> *mut c_char {
    if core.is_null() || request.is_null() {
        return ptr::null_mut();
    }
    std::panic::catch_unwind(|| {
        let request = unsafe { CStr::from_ptr(request) }.to_bytes();
        let response = match serde_json::from_slice::<Request>(request) {
            Err(_) => json!({ "ok": false, "error": "invalid_request" }),
            Ok(request) => {
                let Ok(mut core) = unsafe { &*core }.0.lock() else {
                    return ptr::null_mut();
                };
                match core.call(request) {
                    Ok(value) => json!({ "ok": true, "data": value }),
                    Err(rusqlite::Error::InvalidQuery) => {
                        json!({ "ok": false, "error": "invalid_request" })
                    }
                    Err(_) => json!({ "ok": false, "error": "storage_error" }),
                }
            }
        };
        CString::new(response.to_string()).map_or(ptr::null_mut(), CString::into_raw)
    })
    .unwrap_or(ptr::null_mut())
}

/// # Safety
/// Response must be NULL or a currently owned response from pv_core_call.
#[no_mangle]
pub unsafe extern "C" fn pv_core_free(response: *mut c_char) {
    if !response.is_null() {
        drop(unsafe { CString::from_raw(response) });
    }
}

/// # Safety
/// Core must be NULL or a currently owned handle with no concurrent callers.
#[no_mangle]
pub unsafe extern "C" fn pv_core_close(core: *mut PvCore) {
    if !core.is_null() {
        drop(unsafe { Box::from_raw(core) });
    }
}
