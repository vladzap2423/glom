const path = require("path"),
  QR = require("qrcode"),
  crypto = require("crypto");
const commands = require("./commands.cjs");
module.exports = function (d, dir, remote) {
  const read = (k) => remote("read", k),
    save = (k, v) => remote("write", [[k, v]]),
    systemProxy = () => remote("proxy");
  const state = {},
    accounts = {},
    clients = {},
    active = {};
  let retries = 0,
    retryTimer,
    closing = false;
  const status = (s, label) => d.status(s, label);
  function ready(s, id) {
    accounts[s] = String(id);
    state[s] = { step: "ready", note: s + " подключён" };
    status(s, "Загрузка истории");
  }
  function online(s) {
    d.status(s, "На связи", Date.now());
  }
  function failure(s) {
    delete accounts[s];
    active[s] = false;
    state[s] = { error: s + " · нет связи или вход не завершён" };
    status(s, "Нет связи");
  }
  const wa = "WhatsApp";
  async function whatsapp() {
    const b = await import("../../vendor/baileys/lib/index.js");
    const encode = (x) => JSON.stringify(x, b.BufferJSON.replacer),
      decode = (x) => JSON.parse(x, b.BufferJSON.reviver);
    let creds = decode(await read("wa")) || b.initAuthCreds();
    let names,
      refreshContacts = !!creds.me && !(await read("contacts-loaded-v1"));
    const keys = {
      async get(type, ids) {
        let result = {};
        for (let id of ids) {
          if (
            refreshContacts &&
            type === "app-state-sync-version" &&
            id === "critical_unblock_low"
          )
            continue;
          let v = decode(await read(JSON.stringify([type, id])));
          if (v)
            result[id] =
              type === "app-state-sync-key"
                ? b.proto.Message.AppStateSyncKeyData.fromObject(v)
                : v;
        }
        return result;
      },
      async set(data) {
        const entries = [];
        for (let [type, items] of Object.entries(data))
          for (let [id, v] of Object.entries(items))
            entries.push([JSON.stringify([type, id]), v ? encode(v) : null]);
        await remote("write", entries);
      },
      async clear() {
        await remote("clear");
      },
    };
    const logger = require("pino")({ level: "silent" });
    const proxy = await systemProxy("https://web.whatsapp.com");
    const agent = proxy
      ? new (require("https-proxy-agent").HttpsProxyAgent)(
          "http://" + proxy.server + ":" + proxy.port,
        )
      : undefined;
    const sock = (clients[wa] = b.default({
      agent,
      fetchAgent: agent,
      auth: { creds, keys },
      logger,
      markOnlineOnConnect: false,
      syncFullHistory: true,
      browser: b.Browsers.windows("Desktop"),
    }));
    const current = () => !closing && sock === clients[wa];
    const ev = sock.ev;
    sock.triCommand = (c, p) =>
      commands.whatsapp(
        sock, c, p, read, b.proto.PinInChat.Type.PIN_FOR_ALL,
        () => current() && accounts[wa] === c.a,
      );
    sock.triAction = (c, p) =>
      require("./assets.cjs").wa(sock, c, p, read, agent);
    async function contact(x) {
      if (sock !== clients[wa] || closing || !names || !x.id) return;
      names.update(x);
      try {
        const map = sock.signalRepository.lidMapping;
        if (x.id.endsWith("@lid") && !x.phoneNumber) {
          const phoneNumber = await map.getPNForLID(x.id);
          if (phoneNumber && current()) names.update({ ...x, phoneNumber });
        } else if (x.id.endsWith("@s.whatsapp.net") && !x.lid) {
          const n = x.id.split("@")[0];
          const lid = (await keys.get("lid-mapping", [n]))[n];
          if (lid && current()) names.update({ ...x, lid: lid + "@lid" });
        }
      } catch {}
    }
    for (let event of ["contacts.upsert", "contacts.update"])
      ev.on(event, (items) => items.forEach(contact));
    ev.on("lid-mapping.update", (x) => current() && names?.update(x));
    ev.on(
      "creds.update",
      () =>
        current() &&
        save("wa", encode(creds)).catch(() =>
          status(wa, "Ошибка сохранения сессии"),
        ),
    );
    ev.on("connection.update", async (x) => {
      if (sock !== clients[wa] || closing) return;
      if (x.qr) {
        const image = await QR.toDataURL(x.qr, { width: 300 });
        if (sock !== clients[wa] || closing || accounts[wa]) return;
        state[wa] = {
          qr: image,
          wait: true,
          note: "WhatsApp → Связанные устройства → Привязка устройства",
        };
        status(wa, "Ожидание QR-входа");
      }
      if (x.connection === "open") {
        clearTimeout(retryTimer);
        retryTimer = undefined;
        retries = 0;
        ready(wa, b.jidNormalizedUser(sock.user.id));
        names = require("./contacts.cjs")(d, accounts[wa]);
        for (let row of d.all(
          "select id from chats where s='WhatsApp' and a=?",
          accounts[wa],
        ))
          contact(row);
        if (refreshContacts)
          sock
            .resyncAppState(["critical_unblock_low"], true)
            .then(() => save("contacts-loaded-v1", "1"))
            .catch(() => {})
            .finally(() => {
              refreshContacts = false;
            });
        online(wa);
      }
      if (x.connection === "close") {
        delete accounts[wa];
        state[wa] = {
          wait: true,
          note: "Нет связи с WhatsApp. Повторное подключение…",
        };
        status(wa, "Нет связи");
        if (
          x.lastDisconnect?.error?.output?.statusCode ===
          b.DisconnectReason.loggedOut
        ) {
          try {
            await save("wa", null);
            await keys.clear();
          } catch {
            status(wa, "Ошибка сохранения сессии");
          }
          failure(wa);
        } else scheduleReconnect(sock);
      }
    });
    function chat(x) {
      if (sock !== clients[wa] || closing) return;
      let a = accounts[wa],
        id = x.id;
      if (!a || !id || id === "status@broadcast") return;
      let k = JSON.stringify([wa, a, id]),
        old = d.all("select title,n from chats where k=?", k)[0];
      d.chat(
        wa,
        a,
        id,
        x.name || x.subject || old?.title || names.display(id),
        x.unreadCount ?? old?.n,
      );
      if (!old) d.run("update chats set gap=1 where k=?", k);
      return k;
    }
    function messages(ms) {
      if (sock !== clients[wa] || closing || !accounts[wa]) return;
      let quotes = [];
      for (let m of ms) {
        if (
          !m.key?.remoteJid ||
          !Number.isSafeInteger(Number(m.messageTimestamp) * 1000)
        )
          continue;
        const id = m.key.remoteJid,
          k = chat({ id });
        if (!k || !m.message || !m.key.id) continue;
        if (
          m.message.viewOnceMessage ||
          m.message.viewOnceMessageV2 ||
          m.message.viewOnceMessageV2Extension
        )
          continue;
        let x = b.normalizeMessageContent(m.message, { skipViewOnce: true });
        if (!x || x.protocolMessage) continue;
        if (x.reactionMessage) {
          const r = x.reactionMessage;
          d.reaction(
            k,
            r.key?.id,
            m.key.fromMe ? "self" : m.key.participant || id,
            r.text || "",
            Number(r.senderTimestampMs || Number(m.messageTimestamp) * 1000),
          );
          continue;
        }
        const content = require("../content.cjs");
        const { meta, payload, type, caption } = content.wa(x);
        if (payload?.viewOnce) continue;
        if (payload) {
          const { url, directPath, mediaKey, fileLength } = payload;
          quotes.push([
            "media:" + JSON.stringify([k, m.key.id]),
            encode({ type, data: { url, directPath, mediaKey, fileLength } }),
          ]);
        }
        let author = m.key.fromMe
          ? "Вы"
          : m.pushName || m.key.participant || id;
        if (!m.key.fromMe && id.endsWith("@lid"))
          names.update({
            id,
            notify: m.pushName,
            phoneNumber: m.key.remoteJidAlt,
          });
        d.msg(
          k,
          m.key.id,
          Number(m.messageTimestamp) * 1000,
          author,
          content.body(
            x.conversation || x.extendedTextMessage?.text || caption,
            meta,
          ),
          meta,
        );
        if (!m.key.fromMe) names.link(k, m.key.id, m.key.participant || id);
        quotes.push(["quote:" + JSON.stringify([k, m.key.id]), encode(m.key)]);
      }
      if (quotes.length)
        remote("write", quotes).catch(() =>
          status(wa, "Ошибка сохранения ответов"),
        );
      if (accounts[wa]) online(wa);
    }
    for (let e of ["chats.upsert", "chats.update"])
      ev.on(e, (items) => items.forEach(chat));
    ev.on("messaging-history.set", (x) => {
      if (!current()) return;
      x.contacts?.forEach(contact);
      x.lidPnMappings?.forEach((v) => names?.update(v));
      x.chats?.forEach(chat);
      messages(x.messages || []);
    });
    ev.on("messages.reaction", (items) => {
      if (sock !== clients[wa] || closing || !accounts[wa]) return;
      for (const { key, reaction: r } of items) {
        const id = key?.remoteJid;
        if (!id || !r?.key) continue;
        d.reaction(
          JSON.stringify([wa, accounts[wa], id]),
          key.id,
          r.key.fromMe ? "self" : r.key.participant || id,
          r.text || "",
          Number(r.senderTimestampMs || Date.now()),
        );
      }
    });
    ev.on("messages.update", (items) => {
      if (sock !== clients[wa] || closing || !accounts[wa]) return;
      for (const { key, update } of items) {
        if (!key?.remoteJid || !key.id) continue;
        const k = JSON.stringify([wa, accounts[wa], key.remoteJid]);
        if (update?.messageStubType === b.WAMessageStubType.REVOKE) {
          d.removeMessages(k, [key.id]);
          const suffix = JSON.stringify([k, key.id]);
          remote("write", [["media:" + suffix, null], ["quote:" + suffix, null]])
            .catch(() => status(wa, "Ошибка очистки вложений"));
          continue;
        }
        if (!update?.message) continue;
        const old = d.all(
          "select author,t from msgs where k=? and id=?",
          k,
          key.id,
        )[0];
        if (old)
          messages([
            {
              key,
              message: update.message,
              messageTimestamp: old.t / 1000,
              pushName: old.author,
            },
          ]);
      }
    });
    ev.on("messages.upsert", (x) => messages(x.messages));
    sock.record = messages;
  }

  function scheduleReconnect(previous) {
    if (closing || clients[wa] !== previous || retryTimer) return;
    const delay = Math.min(60000, 2000 * 2 ** Math.min(retries++, 5));
    retryTimer = setTimeout(() => {
      retryTimer = undefined;
      if (closing || clients[wa] !== previous) return;
      whatsapp().catch(() => scheduleReconnect(clients[wa]));
    }, delay);
  }

  function start() {
    if (active[wa]) return;
    active[wa] = true;
    state[wa] = { wait: true, note: "Подключение…" };
    status(wa, "Подключение");
    whatsapp().catch(async () => {
      if (closing) return;
      if (await read("wa").catch(() => null)) {
        status(wa, "Нет связи");
        state[wa] = { wait: true, note: "Повторное подключение…" };
        scheduleReconnect(clients[wa]);
      } else failure(wa);
    });
  }
  // App-state modifications use only the selected chat's last stored message.
  // Never synthesize a message key or query remote history for this operation.
  async function modify(c, change) {
    if (
      closing ||
      c?.s !== wa ||
      !accounts[wa] ||
      accounts[wa] !== c.a ||
      c.k !== JSON.stringify([wa, c.a, c.id]) ||
      !clients[wa]?.chatModify
    )
      throw Error("Chat unavailable");
    const socket = clients[wa];
    const last = d.all(
      "select id,t from msgs where k=? order by t desc,rowid desc limit 1",
      c.k,
    )[0];
    if (
      !last ||
      last.id !== c.lastId ||
      !Number.isSafeInteger(last.t) ||
      last.t < 1000
    )
      throw Error("Missing message timestamp");
    const raw = await read("quote:" + JSON.stringify([c.k, last.id]));
    if (!raw) throw Error("Missing message key");
    const key = JSON.parse(raw);
    if (
      !key ||
      key.id !== last.id ||
      key.remoteJid !== c.id ||
      typeof key.fromMe !== "boolean" ||
      (c.id.endsWith("@g.us") && !key.fromMe && !key.participant)
    )
      throw Error("Invalid message key");
    // The session could have changed while the vault was being read.
    if (
      closing ||
      accounts[wa] !== c.a ||
      clients[wa] !== socket ||
      !socket?.chatModify
    )
      throw Error("Chat unavailable");
    const current = d.all(
      "select id from msgs where k=? order by t desc,rowid desc limit 1",
      c.k,
    )[0];
    if (current?.id !== last.id) throw Error("Chat changed; retry");
    await socket.chatModify(
      {
        ...change,
        lastMessages: [{ key, messageTimestamp: Math.floor(last.t / 1000) }],
      },
      c.id,
    );
    return { note: "Запрос передан WhatsApp" };
  }
  return {
    async init() {
      status(wa, "Не подключён");
      if (await read("wa")) start();
    },
    async close() {
      closing = true;
      clearTimeout(retryTimer);
      clients[wa]?.end(undefined);
    },
    async call(op) {
      if (op === "begin") start();
      return state[wa];
    },
    async markRead(c) {
      return modify(c, { markRead: true });
    },
    async deleteChat(c) {
      return modify(c, { delete: true });
    },
    async action(c, p) {
      if (c.s !== wa || accounts[wa] !== c.a) throw Error();
      return clients[wa].triAction(c, p);
    },
    isReady() {
      return !closing && !!accounts[wa];
    },
    async command(c, request) {
      commands.check(c, request, wa, accounts[wa]);
      return clients[wa].triCommand(c, request);
    },
    async send(c, body) {
      if (c.s !== wa || accounts[wa] !== c.a) throw Error();
      const socket = clients[wa];
      let reply = body.replyToMessageID;
      let opts = {};
      if (reply) {
        let key = JSON.parse(
          await read("quote:" + JSON.stringify([c.k, reply])),
        );
        if (!key) throw Error();
        opts.quoted = {
          key,
          message: {
            conversation: d.all(
              "select body from msgs where k=? and id=?",
              c.k,
              reply,
            )[0].body,
          },
        };
      }
      if (closing || accounts[wa] !== c.a || clients[wa] !== socket) throw Error();
      const m = await socket.sendMessage(c.id, { text: body.text }, opts);
      if (!m?.key?.id || m.key.remoteJid !== c.id || !m.key.fromMe) throw Error();
      socket.record([m]);

      return { note: "Принято клиентом · доставка не подтверждена",
        id: m.key.id, receipt: "submitted" };
    },
  };
};
