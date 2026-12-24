use pingvela_core::{pv_core_call, pv_core_close, pv_core_free, pv_core_open, PvCore};
use serde_json::{json, Value};
use std::ffi::{CStr, CString};
use std::path::PathBuf;
use std::ptr;
use std::time::{SystemTime, UNIX_EPOCH};

struct TestDatabase(PathBuf);

impl TestDatabase {
    fn new() -> Self {
        let nonce = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let directory =
            std::env::temp_dir().join(format!("pingvela-{}-{nonce}", std::process::id()));
        std::fs::create_dir(&directory).unwrap();
        Self(directory)
    }

    fn path(&self) -> PathBuf {
        self.0.join("messages.db")
    }

    fn open(&self, account: &str, key: &[u8; 32]) -> Result<Handle, i32> {
        let path = CString::new(self.path().to_str().unwrap()).unwrap();
        let account = CString::new(account).unwrap();
        let mut handle = ptr::null_mut();
        let code =
            unsafe { pv_core_open(path.as_ptr(), account.as_ptr(), key.as_ptr(), &mut handle) };
        if code == 0 {
            Ok(Handle(handle))
        } else {
            assert!(handle.is_null());
            Err(code)
        }
    }
}

impl Drop for TestDatabase {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

struct Handle(*mut PvCore);

impl Handle {
    fn call(&self, request: Value) -> Value {
        let request = CString::new(request.to_string()).unwrap();
        let reply = unsafe { pv_core_call(self.0, request.as_ptr()) };
        assert!(!reply.is_null());
        let reply_json = unsafe { CStr::from_ptr(reply) }.to_bytes().to_vec();
        unsafe { pv_core_free(reply) };
        serde_json::from_slice(&reply_json).unwrap()
    }
}

impl Drop for Handle {
    fn drop(&mut self) {
        unsafe { pv_core_close(self.0) };
    }
}

fn message(id: &str, t: i64, body: &str) -> Value {
    json!({ "id": id, "t": t, "author": "Анна", "body": body, "meta": {"reply": null} })
}

#[test]
fn encrypted_reopen_pagination_edit_search_and_read_state() {
    let db = TestDatabase::new();
    let test_key = [10; 32];
    let account_a = db.open("max:100", &test_key).ok().unwrap();
    let account_b = db.open("max:200", &test_key).ok().unwrap();
    assert_eq!(
        account_a.call(json!({
            "op": "put", "chat": "shared", "messages": [
                message("first", 1, "секретный текст"),
                message("second", 1, "другой текст"),
                message("third", 2, "третий текст")
            ]
        }))["data"]["written"],
        3
    );
    let page = account_a.call(json!({"op":"history", "chat":"shared", "take":2}));
    assert_eq!(page["data"]["messages"][0]["id"], "third");
    assert_eq!(page["data"]["messages"][1]["id"], "second");
    let next = account_a.call(json!({
        "op":"history", "chat":"shared", "before":page["data"]["next"]
    }));
    assert_eq!(next["data"]["messages"][0]["id"], "first");
    assert!(next["data"]["next"].is_null());
    assert_eq!(
        account_a.call(json!({ "op":"search", "query":"СЕКРЕТНЫЙ текст" }))["data"]["messages"][0]
            ["id"],
        "first"
    );
    assert_eq!(
        account_b.call(json!({ "op":"search", "query":"секретный" }))["data"]["messages"],
        json!([])
    );
    assert_eq!(
        account_a.call(json!({
            "op":"put", "chat":"shared", "messages":[message("first", 10, "новый текст")]
        }))["ok"],
        true
    );
    assert_eq!(
        account_a.call(json!({ "op":"search", "query":"секретный" }))["data"]["messages"],
        json!([])
    );
    let updated = account_a.call(json!({"op":"search", "query":"новый"}));
    assert_eq!(updated["data"]["messages"][0]["id"], "first");
    assert_eq!(updated["data"]["messages"][0]["t"], 1);
    assert_eq!(
        account_a.call(json!({"op":"mark_read", "chat":"shared", "id":"third"}))["data"]
            ["advanced"],
        true
    );
    assert_eq!(
        account_a.call(json!({"op":"mark_read", "chat":"shared", "id":"second"}))["data"]
            ["advanced"],
        false
    );
    assert!(
        account_b.call(json!({"op":"read_state", "chat":"shared"}))["data"]["cursor"].is_null()
    );
    drop(account_a);
    drop(account_b);

    let data = std::fs::read(db.path()).unwrap();
    assert!(!data.starts_with(b"SQLite format 3"));
    assert!(!data
        .windows("новый текст".len())
        .any(|window| window == "новый текст".as_bytes()));
    assert_eq!(db.open("max:100", &[11; 32]).err(), Some(2));
    let reopened = db.open("max:100", &test_key).ok().unwrap();
    assert_eq!(
        reopened.call(json!({"op":"read_state", "chat":"shared"}))["data"]["cursor"]["t"],
        2
    );
}

#[test]
fn rolls_back_a_partial_batch() {
    let db = TestDatabase::new();
    let account = db.open("telegram:100", &[8; 32]).ok().unwrap();
    let failed = account.call(json!({
        "op": "put", "chat": "one",
        "messages":[message("valid", 0, "test"), message("", 1, "invalid")]
    }));
    assert_eq!(failed["error"], "invalid_request");
    let history = account.call(json!({"op":"history", "chat":"one"}));
    assert_eq!(history["data"]["messages"], json!([]));
}
