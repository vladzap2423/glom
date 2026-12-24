#!/bin/sh
set -eu
image=${1:-pingvela:1.0.0-rc.2}
secret() { node -p "require('node:crypto').randomBytes(32).toString('hex')"; }
export PINGVELA_TOKEN=$(secret) PINGVELA_MASTER_KEY=$(secret) PINGVELA_MCP_TOKEN=$(secret)
id=$(docker run --rm --init -d --read-only --cap-drop=ALL --network none \
     --tmpfs /tmp:mode=1777 --tmpfs /data:mode=700,uid=10001 \
     -e PINGVELA_TOKEN -e PINGVELA_MASTER_KEY -e PINGVELA_MCP_TOKEN \
     -e PINGVELA_GRANTS=/data/grants.json "$image" sh -c 'echo "[]" > /data/grants.json; exec node gateway/host.mjs')
trap 'docker stop --time 5 "$id" >/dev/null 2>&1 || true' EXIT
sleep 1
docker exec -i "$id" node --input-type=module <<'JS'
import assert from "node:assert/strict";
import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { StreamableHTTPClientTransport } from "@modelcontextprotocol/sdk/client/streamableHttp.js";
import { PingVelaAccounts, httpTransport } from "@pingvela/sdk";
const { PINGVELA_TOKEN: token, PINGVELA_MCP_TOKEN: agent } = process.env;
const baseUrl = "http://127.0.0.1:8787";
const owner = new PingVelaAccounts(httpTransport({ baseUrl, token }));
const blocked = new PingVelaAccounts(httpTransport({ baseUrl, token: agent }));
await assert.rejects(blocked.list(), { status: 401 });
for (const source of ["Telegram", "Telegram", "WhatsApp", "MAX", "MAX"]) {
  const account = await owner.create(source);
  const api = owner.account(account.id);
  if (source === "Telegram") assert.equal((await api.auth()).step, "keys");
  else assert.equal((await api.auth("poll")).source, source);
}
assert.equal((await owner.list()).length, 5);
const client = new Client({ name: "test", version: "1" });
try {
  await client.connect(new StreamableHTTPClientTransport(new URL("http://127.0.0.1:8788/mcp"),
    { requestInit: { headers: { Authorization: "Bearer " + agent } } }));
  const result = await client.callTool({ name: "list_chats", arguments: {} });
  assert.equal(result.content[0].text, "[]");
} finally { await client.close(); }
console.log("Linux container: isolated slots and MCP OK");
JS
docker exec "$id" node -e 'const t=require("tdl");t.configure({tdjson: require("prebuilt-tdlib").getTdjson(),verbosityLevel:0}); console.log(t.execute({_: "getOption",name:"version"}))'
