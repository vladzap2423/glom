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
  let waiting,
    connected = false,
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
  const tg = "Telegram";
  function prompt(label, canQr = false) {
    return new Promise((resolve) => {
      waiting = resolve;
      state[tg] = {
        canQr,
        fields: [{ id: "value", label }],
        step: crypto.randomUUID(),
      };
    });
  }
  async function telegram(keys) {
    const t = require("tdl");
    let secret =
      (await read("tdkey")) || crypto.randomBytes(32).toString("base64");
    await save("tdkey", secret);
    const client = (clients[tg] = t.createClient({
      ...keys,
      databaseEncryptionKey: secret,
      databaseDirectory: path.join(dir, "td"),
      filesDirectory: path.join(dir, "media"),
      tdlibParameters: { use_message_database: true, use_secret_chats: false },
    }));
    const invoke = (arg) => client.invoke(arg);
    connected = false;
    client.on("update", (u) => {
      if (u._ !== "updateConnectionState" || clients[tg] !== client || closing) return;
      connected = u.state._ === "connectionStateReady";
      if (accounts[tg]) status(tg, connected ? "На связи" : "Переподключение");
    });
    client.on("error", () => status(tg, "Ошибка Telegram"));
    const proxy = await systemProxy("https://my.telegram.org");
    if (proxy) {
      await invoke({
        _: "addProxy",
        proxy: {
          _: "proxy",
          ...proxy,
          type: {
            _: "proxyTypeHttp",
            username: "",
            password: "",
            http_only: false,
          },
        },
        enable: true,
        comment: "Windows",
      });
    } else await invoke({ _: "disableProxy" });
    await client.login({
      type: "user",
      getPhoneNumber: () => prompt("Телефон с кодом страны", true),
      getAuthCode: () => prompt("Код Telegram"),
      getPassword: () => prompt("Пароль двухэтапной проверки"),
      getEmailAddress: () => prompt("Электронная почта"),
      getEmailCode: () => prompt("Код из письма"),
      getName: async () => {
        throw Error();
      },
      confirmOnAnotherDevice: async (link) => {
        const qr = await QR.toDataURL(link, { width: 300 });
        if (!accounts[tg] && !waiting)
          state[tg] = {
            qr,
            wait: true,
            note: "Telegram → Настройки → Устройства → Подключить устройство",
          };
      },
    });
    const me = await invoke({ _: "getMe" });
    ready(tg, me.id);
    await save("telegram", JSON.stringify(keys));
    const key = (id) => JSON.stringify([tg, String(me.id), String(id)]);
    const names = require("./td-names.cjs")(d, String(me.id), invoke, () => closing);
    function chat(c) {
      names.title(c.id, c.title);
      return d.chat(tg, String(me.id), String(c.id), c.title, c.unread_count);
    }
    function message(m) {
      if (m.sending_state) return;
      let x = m.content;
      const content = require("../content.cjs"),
        { meta } = content.telegram(m);
      const { name, peer } = names.sender(m);
      d.msg(
        key(m.chat_id),
        String(m.id),
        m.date * 1000,
        name,
        content.body(x.text?.text || x.caption?.text, meta),
        meta,
      );
      if (peer) names.link(key(m.chat_id), String(m.id), peer);
    }
    client.on("update", (u) => {
      if (
        ["updateMessageContent", "updateMessageEdited", "updateMessageInteractionInfo"].includes(u._)
      )
        invoke({
          _: "getMessage",
          chat_id: u.chat_id,
          message_id: u.message_id,
        })
          .then(message)
          .catch(() => {});
      if (u._ === "updateDeleteMessages" && u.is_permanent && !u.from_cache)
        d.removeMessages(key(u.chat_id), u.message_ids.map(String));
      if (u._ === "updateUser") names.user(u.user);
      if (u._ === "updateChatTitle") {
        names.title(u.chat_id, u.title);
        d.run("update chats set title=? where k=?", u.title, key(u.chat_id));
      }
      if (u._ === "updateNewChat") {
        chat(u.chat);
        if (u.chat.last_message) message(u.chat.last_message);
      }
      if (u._ === "updateChatLastMessage" && u.last_message) message(u.last_message);
      if (["updateNewMessage", "updateMessageSendSucceeded"].includes(u._)) {
        message(u.message);
        online(tg);
      }
      if (u._ === "updateChatReadInbox")
        d.run("update chats set n=? where k=?", u.unread_count, key(u.chat_id));
      if (u._ === "updateMessageSendFailed") status(tg, "Не удалось отправить");
    });
    const seen = new Set(), history = [];
    for (const list of ["chatListMain", "chatListArchive"]) {
      const chat_list = { _: list };
      for (let i = 0; i < 100; i++) {
        try {
          await invoke({ _: "loadChats", chat_list, limit: 100 });
        } catch {
          break;
        }
      }
      const ids = (await invoke({ _: "getChats", chat_list, limit: 10000 }))
        .chat_ids;
      for (let id of ids) {
        if (seen.has(id)) continue;
        seen.add(id);
        let k = key(id);
        try {
          const c = await invoke({ _: "getChat", chat_id: id });
          chat(c);
          if (c.last_message) message(c.last_message);
          history.push(id);
        } catch {
          d.run("update chats set gap=1 where k=?", k);
        }
      }
    }
    // Surface recent conversations before walking deep history.
    let next = 0;
    async function backfill() {
      while (!closing && next < history.length) {
        const id = history[next++], k = key(id);
        try {
          await require("./td-history.cjs")(
            d,
            k,
            id,
            invoke,
            message,
            () => closing,
          );
        } catch {
          d.run("update chats set gap=1 where k=?", k);
        }
      }
    }
    await Promise.all([backfill(), backfill(), backfill()]);
    if (!closing) online(tg);
  }

  let stored;
  function start(keys) {
    if (active[tg]) return;
    active[tg] = true;
    state[tg] = { wait: true, note: "Подключение…" };
    status(tg, "Подключение");
    telegram(keys).catch(async () => {
      try {
        await clients[tg]?.close();
      } finally {
        failure(tg);
      }
    });
  }
  return {
    async init() {
      status(tg, "Не подключён");
      stored = JSON.parse(await read("telegram"));
      if (stored) start(stored);
    },
    async close() {
      closing = true;
      await clients[tg]?.close();
    },
    async call(op, p) {
      const s = tg;
      if (op === "begin") {
        if (s === tg && !active[s] && !stored)
          state[s] = {
            step: "keys",
            fields: [
              { id: "apiId", label: "API ID · my.telegram.org" },
              { id: "apiHash", label: "API Hash" },
            ],
          };
        else start(stored);
      }
      if (op === "answer" && s === tg) {
        if (p.step && p.step !== state[s]?.step) return { ...state[s], error: "Expired step" };
        if (waiting && !p.value && p.method !== "qr") return { ...state[s], error: "Value required" };
        if (waiting && p.method === "qr" && !state[s].canQr) return { ...state[s], error: "QR unavailable" };
        if (waiting && state[s].canQr && p.method === "qr") {
          const previous = state[s],
            resolve = waiting;
          waiting = null;
          state[s] = { wait: true, note: "Запрашиваю QR…" };
          try {
            await clients[tg].invoke({
              _: "requestQrCodeAuthentication",
              other_user_ids: [],
            });
          } catch {
            waiting = resolve;
            state[s] = {
              ...previous,
              error: "QR недоступен. Используйте номер телефона.",
            };
          }
          return state[s];
        }
        if (waiting) {
          let resolve = waiting;
          waiting = null;
          state[s] = { wait: true };
          resolve(p.value);
        } else if (/^\d+$/.test(p.apiId) && /^[a-f0-9]{32}$/i.test(p.apiHash))
          start({ apiId: Number(p.apiId), apiHash: p.apiHash });
        else
          return {
            ...state[s],
            error: "Проверьте API ID и API Hash",
            source: s,
          };
      }
      return { ...state[s], source: s };
    },

    async markRead(c) {
      if (
        c.s !== tg ||
        !accounts[tg] ||
        accounts[tg] !== c.a ||
        !/^-?\d+$/.test(c.id) ||
        !Number.isSafeInteger(Number(c.id))
      )
        throw Error("Invalid chat");
      const client = clients[tg];
      const chat = await client.invoke({ _: "getChat", chat_id: Number(c.id) });
      if (chat.id !== Number(c.id) || accounts[tg] !== c.a)
        throw Error("Unsupported chat");
      const id = chat.last_message?.id;
      if (!id || String(id) !== c.lastId) throw Error("Changed chat");
      await client.invoke({
        _: "viewMessages",
        chat_id: chat.id,
        message_ids: [id],
        source: null,
        force_read: true,
      });
      return { note: "Отметка прочтения передана Telegram" };
    },
    async deleteChat(c) {
      if (
        c.s !== tg ||
        !accounts[tg] ||
        accounts[tg] !== c.a ||
        !/^-?\d+$/.test(c.id) ||
        !Number.isSafeInteger(Number(c.id))
      )
        throw Error("Invalid chat");
      const client = clients[tg];
      const chat = await client.invoke({ _: "getChat", chat_id: Number(c.id) });
      if (
        chat.type?._ !== "chatTypePrivate" ||
        !chat.last_message ||
        String(chat.last_message.id) !== c.lastId ||
        !chat.can_be_deleted_only_for_self ||
        accounts[tg] !== c.a
      )
        throw Error("Deletion unavailable");
      await client.invoke({
        _: "deleteChatHistory",
        chat_id: chat.id,
        remove_from_chat_list: true,
        revoke: false,
      });
      return { note: "История удалена только для вашего аккаунта" };
    },
    async action(c, p) {
      if (c.s !== tg || accounts[tg] !== c.a) throw Error();
      return require("./assets.cjs").td(clients[tg], c, p, path.join(dir, "media"));
    },
    isReady() {
      return !closing && !!accounts[tg] && connected;
    },
    async command(c, request) {
      commands.check(c, request, tg, accounts[tg]);
      const result = await commands.telegram(clients[tg], c, request);
      if (request.op === "deleteMessage") d.removeMessages(c.k, [request.id]);
      return result;
    },
    async send(c, body) {
      if (c.s !== tg || accounts[tg] !== c.a) throw Error();
      let reply = body.replyToMessageID;
      const sent = await require("./td-send.cjs")(clients[tg], {
        _: "sendMessage",
        chat_id: Number(c.id),
        ...(reply
          ? {
              reply_to: {
                _: "inputMessageReplyToMessage",
                message_id: Number(reply),
              },
            }
          : {}),
        input_message_content: {
          _: "inputMessageText",
          text: { _: "formattedText", text: body.text, entities: [] },
        },
      });

      return { note: "Telegram подтвердил отправку", id: String(sent.id), receipt: "accepted" };
    },
  };
};
