import { accountTransport } from "../gateway/accounts.mjs";
import test from "node:test";
import assert from "node:assert/strict";
import { once } from "node:events";
import { randomBytes, randomUUID } from "node:crypto";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { mkdtempSync, rmSync } from "node:fs";
import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { StreamableHTTPClientTransport } from "@modelcontextprotocol/sdk/client/streamableHttp.js";
import { createMcpGateway } from "./index.mjs";
import tricore from "../tricore/index.cjs";

test("MCP Streamable HTTP limits reads and writes to explicit, revocable grants", async t => {
  const dir = mkdtempSync(join(tmpdir(), "pingvela-mcp-"));
  const store = tricore.openStore("live", false, dir, { plaintextFixture: true });
  const core = new tricore.TriCore(store);
  const sent = [];
  core.register("Test", {
    call() {}, close() {},
    async send(chat, message) { sent.push([chat.k, message.text]); return { note: "sent" }; },
  });
  const a = store.chat("Test", "1", "1", "Public");
  const b = store.chat("Test", "2", "1", "Secret");
  store.msg(a, "1", 10, "A", "Allowed");
  store.msg(b, "2", 10, "B", "Private");
  const account = randomUUID();
  let rules = [{ account, key: a, alias: "project" }];
  const token = randomBytes(32).toString("hex");
  const runtime = { get: id => id === account ? core : undefined };
  const owner = accountTransport(runtime,{allowSend:true});
  const server = createMcpGateway(runtime, {
    token, grants: () => rules, allowSend: true,
  });
  const client = new Client({ name: "test", version: "1" });
  t.after(async () => {
    await client.close();
    await new Promise(resolve => server.close(resolve));
    await core.close();
    rmSync(dir, { recursive: true, force: true });
  });
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  const url = new URL("http://127.0.0.1:" + server.address().port + "/mcp");
  assert.equal((await fetch(url, { method: "POST" })).status, 401);
  const headers = { Authorization: "Bearer " + token };
  assert.equal((await fetch(url, { method: "POST", headers: { ...headers, Origin: "https://unknown.example" } })).status, 403);
  await client.connect(new StreamableHTTPClientTransport(url, { requestInit: { headers } }));
  const call = (name, args = {}) => client.callTool({ name, arguments: args });
  assert.deepEqual((await client.listTools()).tools.map(x => x.name), ["list_chats", "read_messages", "check_new_messages", "find_important", "list_groups"]);
  assert.doesNotMatch(JSON.stringify(await call("list_chats")), /Secret/);
  const visible = await call("read_messages", { alias: "project" });
  assert.match(JSON.stringify(visible), /Allowed/);
  const initial = await call("check_new_messages", { alias: "project" });
  assert.deepEqual(JSON.parse(initial.content[0].text), { alias: "project", messages: [], next: { t: 10, row: 1 } });
  store.msg(a, "2", 10, "B", "urgent follow up");
  const incremental = JSON.parse((await call("check_new_messages", { alias: "project", after: { t: 10, row: 1 } })).content[0].text);
  assert.equal(incremental.messages[0].body, "urgent follow up");
  assert.deepEqual(incremental.next, incremental.messages[0].cursor);
  const important = JSON.parse((await call("find_important", { alias: "project", terms: ["urgent", "follow up"] })).content[0].text);
  assert.equal(important.messages.length, 1);
  assert.equal(important.messages[0].id, "2");
  const beyondHistory = JSON.parse((await call("find_important", {
    alias: "project", terms: ["nothing matches"], after: { t: 99, row: 999 },
  })).content[0].text);
  assert.deepEqual(beyondHistory.next, { t: 99, row: 999 });
  assert.equal(JSON.parse((await call("list_groups", {})).content[0].text).length, 0);
  assert.doesNotMatch(JSON.stringify(visible), /Private/);
  assert.equal((await call("read_messages", { alias: "unknown" })).isError, true);
  rules = [{ ...rules[0], send: true }];
  assert.equal((await call("send_message", { alias: "unknown", text: "blocked" })).isError, true);
  await call("send_message", { alias: "project", text: "approved" });
  assert.deepEqual(sent, []);
  const [proposal] = await owner("proposals",{});
  assert.equal(proposal.text,"approved");
  const approval = {id:proposal.id,approve:true};
  await assert.rejects(accountTransport(runtime)("decide",approval),{code:"READ_ONLY"});
  await owner("decide",approval);
  await assert.rejects(owner("decide",approval),{code:"UNKNOWN_PROPOSAL"});
  assert.deepEqual(sent, [[a, "approved"]]);
  await call("send_message",{alias:"project",text:"revoked"});
  const [second] = await owner("proposals",{});
  rules = [];
  await assert.rejects(owner("decide",{id:second.id,approve:true}),{code:"REVOKED"});
  assert.equal(sent.length,1);
  rules = [];
  assert.equal((await call("read_messages", { alias: "project" })).isError, true);
});

test("optional MCP tools enforce per-chat flags and only share bounded local input", async t => {
  const dir = mkdtempSync(join(tmpdir(), "pingvela-mcp-local-"));
  const store = tricore.openStore("live", false, dir, { plaintextFixture: true });
  const core = new tricore.TriCore(store);
  const first = store.chat("Test", "1", "1", "Granted chat");
  const second = store.chat("Test", "2", "1", "Other chat");
  store.msg(first, "one", 10, "A", "Allowed", {
    files: [{ kind: "voice", index: 0, mimeType: "audio/ogg" },
      { kind: "audio", index: 1 }],
  });
  store.msg(first, "two", 20, "Вы", "Reply");
  store.msg(second, "elsewhere", 10, "B", "Private", { files: [{ kind: "voice", index: 0 }] });
  const account = randomUUID();
  const token = randomBytes(32).toString("hex");
  let rules = [
    { account, key: first, alias: "project", stats: true, draft: true, transcribe: true },
    { account, key: second, alias: "other" },
  ];
  const draftInputs = [];
  const voiceInputs = [];
  const server = createMcpGateway({ get: id => id === account ? core : undefined }, {
    token, grants: () => rules, allowStats: true,
    suggestDraft: async input => {
      draftInputs.push(input);
      return "Suggested reply";
    },
    transcribeVoice: async input => {
      voiceInputs.push(input);
      if (voiceInputs.length > 1) rules = rules.map(rule => ({ ...rule, transcribe: false }));
      return "Voice transcription";
    },
  });
  const client = new Client({ name: "test", version: "1" });
  t.after(async () => {
    await client.close();
    await new Promise(resolve => server.close(resolve));
    await core.close();
    rmSync(dir, { recursive: true, force: true });
  });
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  const url = new URL("http://127.0.0.1:" + server.address().port + "/mcp");
  const headers = { Authorization: "Bearer " + token };
  await client.connect(new StreamableHTTPClientTransport(url, { requestInit: { headers } }));
  const call = (name, args) => client.callTool({ name, arguments: args });
  const data = result => JSON.parse(result.content[0].text);

  assert.deepEqual((await client.listTools()).tools.map(tool => tool.name), [
    "list_chats", "read_messages", "check_new_messages", "find_important", "list_groups", "chat_stats", "suggest_draft", "transcribe_voice",
  ]);
  assert.deepEqual(data(await call("chat_stats", { alias: "project", since: 10, until: 20 })),
    { messages: 1, incoming: 1, outgoing: 0, first: 10, last: 10 });
  assert.equal((await call("chat_stats", { alias: "other" })).isError, true);
  assert.deepEqual(data(await call("suggest_draft", { alias: "project", prompt: "Reply briefly" })),
    { text: "Suggested reply" });
  assert.deepEqual(draftInputs, [{ prompt: "Reply briefly", messages: [
    { author: "A", body: "Allowed" }, { author: "Вы", body: "Reply" },
  ] }]);
  assert.deepEqual(store.all("select * from drafts"), []);
  assert.equal((await call("suggest_draft", { alias: "other", prompt: "blocked" })).isError, true);
  assert.equal((await call("transcribe_voice", { alias: "project", id: "elsewhere" })).isError, true);
  assert.equal((await call("transcribe_voice", { alias: "project", id: "one", index: 1 })).isError, true);
  assert.equal((await call("transcribe_voice", { alias: "other", id: "elsewhere" })).isError, true);
  const voice = { alias: "project", id: "one" };
  assert.deepEqual(voiceInputs, []);
  assert.deepEqual(data(await call("transcribe_voice", voice)), { text: "Voice transcription" });
  assert.deepEqual(voiceInputs, [{ account, key: first, id: "one", index: 0, mimeType: "audio/ogg" }]);
  assert.equal((await call("transcribe_voice", voice)).isError, true);
  assert.equal((await call("transcribe_voice", voice)).isError, true);
  assert.equal(voiceInputs.length, 2);
});
