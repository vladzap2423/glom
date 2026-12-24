const { BrowserWindow, session } = require("electron");
const { randomUUID } = require("node:crypto");
const { readPage, sync } = require("./webk.cjs");
const home = "https://web.telegram.org/k/";
const allowed = (url) => {
  try {
    const u = new URL(url);
    return (
      u.origin === "https://web.telegram.org" &&
      u.pathname.startsWith("/k/") &&
      !u.search &&
      !u.username &&
      !u.password
    );
  } catch {
    return false;
  }
};

module.exports = function (d, native) {
  d.db.exec(
    "create table if not exists web_profile(id text primary key, connected integer)",
  );
  let profile = d.all("select * from web_profile")[0],
    win,
    timer,
    closing = false,
    busy = false,
    last = "",
    lastTime = 0,
    mode = !!profile;
  const account = () => "web-" + profile.id;
  const status = (label, t) => {
    if (label !== last || t) {
      d.status("Telegram", label, t);
      last = label;
    }
  };
  function detach() {
    d.db.exec("begin immediate");
    try {
      d.run("delete from chats where s='Telegram' and a=?", account());
      d.run("delete from web_profile");
      d.run("update status set t=null where s='Telegram'");
      d.db.exec("commit");
    } catch (e) {
      d.db.exec("rollback");
      throw e;
    }
    profile = null;
    lastTime = 0;
  }
  function stop() {
    clearInterval(timer);
    const old = win;
    win = null;
    old?.destroy();
  }
  async function forget() {
    const part = partition();
    stop();
    detach();
    mode = false;
    status("Не подключён");
    await part.clearStorageData();
    await part.clearCache();
    return { note: "Профиль Telegram Web отключён на компьютере." };
  }
  function partition() {
    return session.fromPartition("persist:tri-telegram-" + profile.id);
  }
  async function scan() {
    const w = win;
    if (
      !w ||
      busy ||
      closing ||
      w.webContents.isLoadingMainFrame() ||
      !allowed(w.webContents.getURL())
    )
      return;
    busy = true;
    try {
      const data = await w.webContents.executeJavaScriptInIsolatedWorld(1002, [
        { code: "(" + readPage.toString() + ")()" },
      ]);
      if (w !== win || closing) return;
      if (data.login) {
        // WebK briefly renders its auth shell while restoring a persisted
        // session. Never delete the profile or its history during that phase.
        status("Ожидание QR-входа");
      } else if (!data.online) status("Web · нет связи");
      else if (data.rows?.length || data.messages?.length) {
        const now = Date.now();
        const wasConnected = !!profile.connected;
        const mark = JSON.stringify(data);
        if (mark !== w.snapshot) {
          sync(d, account(), data, now);
          w.snapshot = mark;
        }
        if (!profile.connected) {
          profile.connected = 1;
          d.run("update web_profile set connected=1");
        }
        if (!wasConnected && !w.isDestroyed()) w.hide();
        if (now - lastTime > 30000 || last !== "Web · частично") {
          status("Web · частично", now);
          lastTime = now;
        }
      } else status("Web · нет видимых чатов");
    } catch {
      if (win === w) status("Web · ошибка чтения");
    } finally {
      busy = false;
    }
  }
  // A TDLib session owns its own numeric account and message IDs.
  // Never send using a WebK profile, even if a contact has the same name.
  let nativeLogin = false;
  function launch(show, peer) {
    if (!win) {
      const part = partition();
      part.setPermissionRequestHandler((_w, _p, done) => done(false));
      part.setPermissionCheckHandler(() => false);
      part.on("will-download", (e) => e.preventDefault());
      const w = (win = new BrowserWindow({
        width: 1100,
        height: 790,
        show: false,
        autoHideMenuBar: true,
        webPreferences: {
          session: part,
          sandbox: true,
          contextIsolation: true,
          nodeIntegration: false,
          webSecurity: true,
          backgroundThrottling: false,
          devTools: false,
        },
      }));
      w.webContents.setWindowOpenHandler(() => ({ action: "deny" }));
      for (const event of ["will-navigate", "will-redirect"])
        w.webContents.on(event, (e, url) => {
          if (!allowed(url)) e.preventDefault();
        });
      w.on("close", (e) => {
        if (!closing) {
          e.preventDefault();
          w.hide();
        }
      });
      w.webContents.on("render-process-gone", () => {
        if (win === w) {
          stop();
          status("Web · остановлен");
        }
      });
      status("Telegram Web · подключение");
      w.loadURL(home).catch(() => {
        if (win === w) status("Web · нет связи");
      });
      timer = setInterval(scan, 2200);
    }
    if (peer && /^-?[1-9]\d{0,19}$/.test(peer) && profile.connected)
      win.loadURL(home + "#" + encodeURIComponent(peer)).catch(() => {});
    if (show) {
      win.show();
      win.focus();
      if (last === "Web · нет связи") win.loadURL(home).catch(() => {});
    }
  }
  if (native.hasKeys()) mode = false;
  if (mode) launch(false);
  return {
    async call(op, p) {
      if (op === "forget" && mode) return forget();
      if (op === "begin" && p.method !== "web") nativeLogin = true;
      if (nativeLogin && p.method !== "web") {
        const answer = await native.call(op,p);
        if (mode && op === "answer" && p.apiId && answer?.wait) {
          stop();
          mode = false;
        }
        return answer;
      }
      if (op === "begin" && p.method === "web") {
        if (!mode && p.peer) return {note:"Сохранённая история"};
        nativeLogin = false;
        if (!mode) {
          if (
            native.hasKeys() ||
            d.all(
              "select 1 from chats where s='Telegram' and a not like 'web-%'",
            ).length
          )
            throw Error();
          if (!profile) {
            profile = { id: randomUUID(), connected: 0 };
            d.run("insert into web_profile values(?,0)", profile.id);
          }
          mode = true;
        }
        launch(p.show !== false && (!profile.connected || last==="Ожидание QR-входа"), p.peer);
        return {
          web: true,
          note: "Входите только в окне Telegram Web. Закрытие окна оставит синхронизацию в фоне.",
        };
      }
      if (mode) return { web: true, note: last };
      return native.call(op, p);
    },
    async send(c, payload) {
      if (mode || c?.a?.startsWith("web-")) throw Error("Web read only");
      return native.send(c, payload);
    },
    async close() {
      closing = true;
      stop();
      await native?.close();
    },
    ...Object.fromEntries(
      ["action", "markRead", "deleteChat", "command"].map((op) => [
        op,
        async (...args) => {
          if (mode || args[0]?.a?.startsWith("web-"))
            throw Error("Web read only");
          return native[op](...args);
        },
      ]),
    ),
  };
};
