#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
dest="$PWD/releases/PingVela-MCP-Bot.zip"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
mkdir -p releases "$stage/PingVela-MCP-Bot"
cp mcp/watch{,.test}.mjs "$stage/PingVela-MCP-Bot/"
sed 's|\[облачный MCP\](../deploy/README.md)|облачный MCP|g' mcp/MAC.md > "$stage/PingVela-MCP-Bot/README.md"
node --input-type=module - "$stage/PingVela-MCP-Bot" <<'JS'
import {readFileSync,writeFileSync} from "node:fs";
const version = JSON.parse(readFileSync("package-lock.json")).packages["node_modules/@modelcontextprotocol/sdk"].version;
writeFileSync(process.argv[2]+"/package.json",JSON.stringify({name:"pingvela-watch",version:"0.9.26",private:true,type:"module",engines:{node:">=22.13.0"},scripts:{test:"node --test watch.test.mjs"},dependencies:{"@modelcontextprotocol/sdk":version}},null,2)+"\n");
JS
(cd "$stage/PingVela-MCP-Bot"; npm install --ignore-scripts --no-audit --no-fund --prefer-offline; npm test)
(cd "$stage"; COPYFILE_DISABLE=1 zip -q -X "$stage/bot.zip" PingVela-MCP-Bot/{README.md,watch.mjs,watch.test.mjs,package.json,package-lock.json})
unzip -tq "$stage/bot.zip"
mv "$stage/bot.zip" "$dest"
