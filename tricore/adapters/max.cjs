const commands = require("./commands.cjs");
const fs = require("fs"),
  path = require("path"),
  qr = require("qrcode"),
  { spawn } = require("child_process"),
  { createInterface } = require("readline");
module.exports = function (d, dir, safe, pythonPath) {
  const python =
    pythonPath ||
    (process.platform === "win32"
      ? path.join(__dirname, "../..", ".max-env", "Scripts", "python.exe")
      : path.join(__dirname, "../..", ".max-env", "bin", "python"));
  const file = path.join(dir, "max.bin");
  const content = require("../content.cjs");
  const peerNames = new Map();
  d.db.exec(
    "create table if not exists max_progress(k text primary key,head text,resume integer,newest text)",
  );
  // Queue only chats containing legacy attachment placeholders. Preserve active
  // pagination and existing gap flags while the old history is enriched.
  d.db.exec(
    "create table if not exists max_content_migrations(version integer primary key); create table if not exists max_content_queue(k text primary key); create table if not exists max_content_gap_guard(k text primary key)",
  );
  d.db.exec("begin immediate");
  try {
    if (!d.all("select 1 from max_content_migrations where version=2").length) {
      d.run(`insert or ignore into max_content_queue
        select distinct c.k from chats c join msgs m using(k)
        left join details d on d.k=m.k and d.id=m.id
        where c.s='MAX' and trim(m.body) in ('','［Вложение］','[Вложение]')
        and d.k is null`);
      d.run(
        "insert or ignore into max_content_gap_guard select c.k from chats c join max_content_queue q using(k) where c.gap=1",
      );
      d.run("insert into max_content_migrations values(2)");
    }
    d.db.exec("commit");
  } catch (e) {
    d.db.exec("rollback");
    throw e;
  }
  function queueEnrichment(account) {
    d.db.exec("begin immediate");
    try {
      const rows = d.all(
        `select q.k from max_content_queue q join chats c using(k)
        left join max_progress p using(k) where c.s='MAX' and c.a=?
        and p.resume is null limit 3`,
        account,
      );
      for (const { k } of rows) {
        d.run(
          "update max_progress set head=null,resume=null,newest=null where k=?",
          k,
        );
        d.run("delete from max_content_queue where k=?", k);
      }
      d.db.exec("commit");
    } catch (e) {
      d.db.exec("rollback");
      throw e;
    }
  }
  let retryTimer,
    retries = 0,
    closed = false,
    child,
    account,
    state = {},
    seq = 0,
    pending = new Map(),
    timer;
  function post(data) {
    if (!child?.stdin.writable) throw Error();
    child.stdin.write(JSON.stringify(data) + "\n");
  }
  function status(label, t) {
    d.status("MAX", label, t);
  }
  function poll() {
    queueEnrichment(account);
    let heads = Object.fromEntries(
      d
        .all(
          "select id,head,resume,newest from chats c left join max_progress using(k) where s='MAX' and a=?",
          account,
        )
        .map((x) => [x.id, x]),
    );
    post({ heads });
  }
  function start() {
    clearTimeout(retryTimer);
    if (closed) throw Error();
    if (child) return state;
    if (!fs.existsSync(python)) {
      status("Адаптер не установлен");
      return {
        error:
          "Нужна проверенная среда MAX. Доступен только тестовый вход после разрешения.",
      };
    }
    let vault = fs.existsSync(file)
      ? safe.decryptString(fs.readFileSync(file))
      : null;
    let proc = (child = spawn(
      python,
      ["-I", "-X", "utf8", path.join(__dirname, "max_worker.py")],
      { cwd: dir, windowsHide: true, stdio: ["pipe", "pipe", "ignore"] },
    ));
    state = { max: true, wait: true, note: "Подключение MAX…" };
    status("Подключение");
    let reason = "Нет связи",
      retry = true;
    function stop() {
      if (proc !== child) return;
      const awaitingLogin = !!(state.raw || state.fields);
      child = null;
      account = null;
      clearTimeout(timer);
      proc.kill();
      state = {
        error: "MAX · " + reason,
      };
      status(reason);
      if (
        !closed &&
        retry &&
        !awaitingLogin &&
        fs.existsSync(file) &&
        retries < 5
      ) {
        const delay = 3000 * 2 ** retries++;
        retryTimer = setTimeout(() => {
          try {
            start();
          } catch {
            status("Ошибка сессии");
          }
        }, delay);
      }
      for (let f of pending.values()) f(false);
      pending.clear();
    }
    proc.on("error", stop).on("close", stop);
    proc.stdin.on("error", stop);
    createInterface({ input: proc.stdout }).on("line", (line) => {
      if (child !== proc) return;
      try {
        let x = JSON.parse(line);
        if (x.failure) {
          retry = x.retry === true;
          reason = retry
            ? "Нет связи"
            : x.failure === "ValidationError"
              ? "Ошибка формата MAX · " + x.line
              : "MAX · " + x.failure + " · " + x.line;
          stop();
          return;
        }
        if (x.syncError) {
          reason = "Ошибка синхронизации MAX · " + x.syncError;
          stop();
          return;
        }
        if ("vault" in x) {
          if (x.vault) {
            fs.writeFileSync(file + ".tmp", safe.encryptString(x.vault));
            fs.renameSync(file + ".tmp", file);
          } else {
            d.activateMax(null);
            account = null;
            peerNames.clear();
            if (fs.existsSync(file)) fs.unlinkSync(file);
          }
        } else if (x.qr) {
          d.activateMax(null);
          account = null;
          peerNames.clear();
          status("Ожидание QR-входа");
          state = {
            max: true,
            wait: true,
            raw: x.qr,
            note: "Отсканируйте код в MAX на телефоне с тестовой учётной записью",
          };
        } else if (x.password)
          state = {
            max: true,
            fields: [{ id: "password", label: "Пароль MAX" }],
          };
        else if (x.account) {
          d.activateMax(x.account);
          peerNames.clear();
          account = x.account;
          state = { step: "ready", note: "MAX подключён" };
          status("Загрузка");
          poll();
        } else if (!account && (x.chat || x.mid || x.checkpoint || x.done))
          return;
        else if (x.chat) {
          const k = d.chat("MAX", account, x.chat, x.title, x.unread);
          if (x.direct && x.title !== x.chat) {
            peerNames.set(k, x.title);
            d.run(
              "update msgs set author=? where k=? and author<>? and author<>'Вы'",
              x.title,
              k,
              x.title,
            );
          }
        } else if (x.mid) {
          const k = JSON.stringify(["MAX", account, x.chatId]);
          if (x.live)
            d.run(
              "insert or ignore into chats(k,s,a,id,title,n,gap) values(?,'MAX',?,?,?,?,1)",
              k,
              account,
              x.chatId,
              x.chatId,
              +(x.author !== "Вы"),
            );
          d.msg(
            k,
            x.mid,
            x.time,
            x.author === "Вы" ? "Вы" : peerNames.get(k) || x.author,
            content.body(x.body, x.meta || { files: [] }),
            x.meta,
          );
        } else if (x.checkpoint) {
          const k = JSON.stringify(["MAX", account, x.checkpoint]);
          d.run(
            "insert or replace into max_progress values(?,?,?,?)",
            k,
            x.head,
            x.resume,
            x.newest,
          );
          d.run(
            "update chats set gap=max(?,exists(select 1 from max_content_gap_guard where k=chats.k)) where k=?",
            +x.gap,
            k,
          );
        } else if (x.gap)
          d.run(
            "update chats set gap=1 where s='MAX' and a=? and id=?",
            account,
            x.gap,
          );
        else if (x.done) {
          retries = 0;
          status("На связи", Date.now());
          timer = setTimeout(() => {
            try {
              poll();
            } catch {
              stop();
            }
          }, 20000);
        } else if (x.deleted && account) {
          const { chat, ids } = x.deleted;
          d.removeMessages(JSON.stringify(["MAX", account, chat]), ids);
        } else if (x.sent) pending.get(x.sent)?.(x.ok, x.data, x.messageId);
      } catch (e) {
        reason = "Ошибка адаптера " + (e.code || e.name);
        stop();
      }
    });
    post({ vault });
    return state;
  }
  if (
    !fs.existsSync(file) ||
    d.all("select distinct a from chats where s='MAX' limit 2").length > 1
  )
    d.activateMax(null);
  status("Не подключён");
  if (fs.existsSync(file))
    try {
      start();
    } catch {
      status("Ошибка сессии");
    }
  return {
    close() {
      closed = true;
      clearTimeout(retryTimer);
      clearTimeout(timer);
      const proc = child;
      child = null;
      account = null;
      for (const finish of pending.values()) finish(false);
      proc?.kill();
    },
    async call(action, p) {
      const op = {
        begin: "maxStart",
        poll: "maxPoll",
        answer: "maxPassword",
        forget: "maxForget",
      }[action];
      if (op === "maxStart") state = start();
      if (op === "maxPassword" && state.fields) {
        post({ password: p.password });
        state = { max: true, wait: true, note: "Проверка…" };
      }
      if (op === "maxForget") {
        clearTimeout(retryTimer);
        clearTimeout(timer);
        const proc = child;
        child = null;
        account = null;
        proc?.kill();
        peerNames.clear();
        for (const finish of pending.values()) finish(false);
        d.activateMax(null);
        state = {};
        status("Не подключён");
        if (fs.existsSync(file)) fs.unlinkSync(file);
        return { note: "Сессия удалена локально" };
      }
      if (state.raw)
        return {
          max: true,
          wait: true,
          note: state.note,
          qr: await qr.toDataURL(state.raw, { width: 300 }),
        };
      return state;
    },
    async markRead(c) {
      if (closed || c.s !== "MAX" || !account || account !== c.a) throw Error();
      const last = d.all(
        "select id from msgs where k=? order by t desc,rowid desc limit 1",
        c.k,
      )[0];
      if (!last || last.id !== c.lastId || !/^\d+$/.test(last.id))
        throw Error();
      return this.send(c, { op: "markRead", id: last.id });
    },
    async action(c, p) {
      if (p.op === "upload" && ["sticker", "animation"].includes(p.kind))
        throw Error("MAX does not support this upload kind");
      return this.send(c, p);
    },
    async isReady() {
      if (closed || !child || !account) return false;
      try {
        await this.send({ s: "MAX", a: account }, { op: "isReady" });
        return true;
      } catch {
        return false;
      }
    },
    async command(c, request) {
      commands.check(c, request, "MAX", account);
      if (request.op === "sendAlbum") await commands.album(request.files);
      const { op, id, text, files, to } = request;
      return this.send(c, { op, id, text, files, target: to?.id });
    },
    async send(c, body) {
      if (closed || c.s !== "MAX" || !account || account !== c.a || pending.size >= 32)
        throw Error("MAX unavailable");
      let id = ++seq;
      return new Promise((resolve, reject) => {
        const timeout = body.op === "isReady" ? 3000 : body.op ? 90000 : 30000;
        let expire = setTimeout(() => finish(false), timeout);
        function finish(ok, data, messageId) {
          clearTimeout(expire);
          pending.delete(id);
          if (ok && data) return resolve(Buffer.from(data, "base64"));
          if (ok)
            resolve({
              ...(messageId ? { id: messageId, receipt: "accepted" } : {}),
              note:
                body.op === "markRead"
                  ? "Чат отмечен прочитанным"
                  : commands.capabilities("MAX").includes(body.op)
                    ? "MAX принял команду"
                    : "MAX принял сообщение",
            });
          else reject(Error());
        }
        pending.set(id, finish);
        try {
          post({
            account,
            chat: c.id,
            seq: id,
            deadline: Date.now() + timeout - Math.min(5000, timeout / 3),
            ...body,
          });
        } catch {
          finish(false);
        }
      });
    },
  };
};
