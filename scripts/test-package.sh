#!/bin/sh
set -eu
root=$PWD
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
cd "$dir"
echo '{"private":true,"type":"module"}' > package.json
npm install --ignore-scripts --no-audit --no-fund "$root/releases/glom-runtime-1.0.0-rc.2.tgz" "$root/releases/glom-sdk-1.0.0-rc.2.tgz" @types/node@24
node node_modules/@glom/runtime/vendor/verify.cjs
cat > check.ts <<'TYPESCRIPT'
import { openRuntime, GlomAccounts, accountTransport } from "@glom/runtime";
import { randomBytes } from "node:crypto";
import assert from "node:assert/strict";
const host = await openRuntime({dir:"./data", masterKey: randomBytes(32)});
try {
  const api = new GlomAccounts(accountTransport(host));
  const { id } = await api.create("Telegram");
  assert.equal((await api.account(id).auth()).step, "keys");
  const second = await api.create("MAX");
  assert.equal((await api.account(second.id).auth("poll")).source, "MAX");
  console.log("Installed Glom runtime OK");
} finally { await host.close(); }
TYPESCRIPT
"$root/node_modules/.bin/tsc" --strict --module nodenext --target es2022 check.ts
node check.js
