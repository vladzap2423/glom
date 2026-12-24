// Run only against a selected owner gateway. Never create a session or change read state.
import { PingVelaAccounts, httpTransport } from "@pingvela/sdk";
const { PINGVELA_TOKEN: token, PINGVELA_TEST_URL: baseUrl } = process.env;
if (!baseUrl || !token) throw Error("Set PINGVELA_TEST_URL and PINGVELA_TOKEN");
const owner = new PingVelaAccounts(httpTransport({baseUrl,token}));
const slots = await owner.list();
const counts = new Map();
for (const {source,id} of slots) {
  const account = owner.account(id);
  const number = (counts.get(source) ?? 0)+1;
  counts.set(source,number);
  try {
    const status = await account.status();
    const [chat] = await account.chats({take:1});
    if (!chat || chat.source!==source || !status.some(entry=>entry.source===source))
      throw Error("No history");
    const page = await account.messages(chat.key,{take:10});
    if (!page.length || page.some(m=>m.key!==chat.key)) throw Error("Missing history");
    const before = page.at(-1).cursor;
    const more = await account.messages(chat.key,{take:10,before});
    if (more.some(m=>m.key!==chat.key || page.some(prev=>prev.id===m.id))) throw Error("Pagination failed");
    const {cursor:since} = await account.changes();
    await account.changes({since,waitMs:100});
    console.log(source,number,"history and cursor OK");
  } catch {
    process.exitCode = 1;
    console.error(source,number,"unavailable, empty history or invalid response");
  }
}
if (!slots.length) throw Error("No profiles");
console.log("Profiles checked:",slots.length);
