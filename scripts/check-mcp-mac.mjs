// Launched only from the isolated Mac XCTest fixture. Never use a user's key or socket.
import assert from "node:assert/strict";
import { randomBytes } from "node:crypto";
import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { StdioClientTransport } from "@modelcontextprotocol/sdk/client/stdio.js";
import { pollOnce } from "../mcp/watch.mjs";
import { join, dirname } from "node:path";
const command = process.env.PV_MCP_TEST_COMMAND;
const socket = process.env.PV_TEST_SOCKET;
assert.ok(command && socket && socket.includes("/pv-agent-") && process.env.PV_TEST_SECRET);
const transport = token => new StdioClientTransport({command, args: [], env:{
  PINGVELA_MCP_SOCKET: socket, PINGVELA_MCP_TOKEN: token
}});
const client = () => new Client({ name: "pingvela-fixture", version: "1.0" });
const wrong = client();
try {
  await assert.rejects(wrong.connect(transport(randomBytes(32).toString("base64"))));
} finally { await wrong.close(); }
const good = client();
try {
  await good.connect(transport(process.env.PV_TEST_SECRET));
  assert.deepEqual((await good.listTools()).tools.map(t=>t.name), [
    "list_chats", "list_groups", "read_messages", "check_new_messages",
    "find_important", "chat_stats", "send_message", "proposal_status"
  ]);
  const callTool = (name, args) => good.callTool({name, arguments: args});
  const get = async (name,args={}) => {
    const result = await callTool(name,args);
    assert.ok(!result.isError);
    return JSON.parse(result.content[0].text);
  };
  const alias = "fixture";
  const chat = (await get("list_chats"))[0];
  assert.equal(chat.alias, alias);
  assert.equal((await get("list_groups"))[0].alias, alias);
  assert.ok((await callTool("read_messages",{alias:"private"})).isError);
  const unread = await get("check_new_messages",{alias});
  assert.equal(unread.messages.length, 0);
  assert.deepEqual(unread.next,{t:11,row:3});
  const matches = await get("find_important", {alias, terms:["urgent"], after:{t:10,row:1}});
  assert.deepEqual(matches.messages.map(x=>x.id), ["m2"]);
  const config = {alias, terms:["urgent"],command, take:10,statePath:join(dirname(socket),"state.json")};
  assert.deepEqual(await pollOnce({callTool,config}), []);
  if (process.env.PV_TEST_DIRECT === "1") {
    assert.equal(chat.sendMode, "direct");
    const requestId = "1b660000-8900-4000-8000-000000000001";
    const args = {alias, text:"synthetic direct fixture", requestId};
    const sent = await get("send_message", args);
    assert.equal(sent.id.toLowerCase(), requestId);
    assert.equal(sent.state, "accepted");
    const repeated = await get("send_message", args);
    assert.deepEqual(repeated, sent);
    assert.ok((await callTool("send_message", {
      alias, text:"different payload", requestId
    })).isError);
    assert.equal((await get("proposal_status", {alias, id:requestId})).state, "accepted");
  } else {
    assert.equal(chat.sendMode, "review");
    const proposal = await get("send_message",{alias, text:"test proposal only"});
    assert.equal(proposal.state,"awaiting_owner");
    assert.equal((await get("proposal_status",{alias,id:proposal.id})).state,"awaiting_owner");
  }
} finally { await good.close(); }
