// Run with node tricore/example.cjs. No network or user profile.
const { TriCore, openStore } = require("./index.cjs");
const fs = require("node:fs"),
  path = require("node:path"),
  os = require("node:os");
async function example() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "tri-example-"));
  const store = openStore("live", false, dir, { key: require("node:crypto").randomBytes(32) });
  const core = new TriCore(store);
  const exampleSource = {
    async call(op) {
      if (op !== "begin") return {};
      const k = store.chat("Example", "account-A", "chat-7", "План поездки", 1);
      store.msg(k, "m-1", Date.now(), "Ольга", "Встречаемся у вокзала");
      store.status("Example", "Локальный пример", Date.now());
      return { note: "Готово" };
    },
    close() {},
  };
  try {
    core.register("Example", exampleSource);
    await core.auth("Example");
    const [chat] = core.chats({ unread: true });
    console.log(chat.title, core.messages(chat.k)[0].body);
  } finally {
    await core.close();
  }
}
example().catch(() => {
  process.exitCode = 1;
});
