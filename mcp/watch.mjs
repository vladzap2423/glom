#!/usr/bin/env node
import { createHash, randomUUID } from "node:crypto";
import { mkdir, readFile, rename, writeFile } from "node:fs/promises";
import { dirname, resolve } from "node:path";
import { pathToFileURL } from "node:url";
import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { StreamableHTTPClientTransport } from "@modelcontextprotocol/sdk/client/streamableHttp.js";
import { StdioClientTransport } from "@modelcontextprotocol/sdk/client/stdio.js";

const hash = value => createHash("sha256").update(value).digest("hex");
const cursorAfter = (a, b) => !b || a.t > b.t || (a.t === b.t && a.row > b.row);
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));

export function parseWatchConfig(env = process.env, argv = process.argv.slice(2)) {
  const args = new Map();
  let once = false;
  for (const arg of argv) {
    if (arg === "--once") once = true;
    else if (arg.startsWith("--") && arg.includes("=")) {
      const split = arg.indexOf("="); args.set(arg.slice(2, split), arg.slice(split + 1));
    } else throw Error("Use --once or --name=value options");
  }
  const alias = args.get("alias") ?? env.PINGVELA_MCP_ALIAS;
  const rawTerms = args.get("terms") ?? env.PINGVELA_MCP_TERMS;
  const terms = (rawTerms ?? "").split(",").map(x => x.trim()).filter(Boolean);
  const intervalMs = Number(args.get("interval") ?? env.PINGVELA_MCP_INTERVAL_MS ?? 10000);
  const take = Number(args.get("take") ?? env.PINGVELA_MCP_WATCH_TAKE ?? 50);
  if (!alias || !/^[A-Za-z0-9_-]{1,64}$/.test(alias)) throw Error("Set PINGVELA_MCP_ALIAS to a granted chat alias");
  if (!terms.length || terms.length > 20 || terms.some(x => x.length > 128)) throw Error("Set PINGVELA_MCP_TERMS to 1–20 comma-separated phrases (max 128 characters each)");
  if (!Number.isInteger(intervalMs) || intervalMs < 1000 || intervalMs > 3600000) throw Error("Interval must be 1000–3600000 ms");
  if (!Number.isInteger(take) || take < 1 || take > 50) throw Error("Take must be 1–50");
  return { alias, terms, author: args.get("author") ?? env.PINGVELA_MCP_AUTHOR ?? undefined,
    intervalMs, take, once, url: args.get("url") ?? env.PINGVELA_MCP_URL,
    command: args.get("command") ?? env.PINGVELA_MCP_COMMAND,
    token: env.PINGVELA_MCP_TOKEN, statePath: args.get("state") ?? env.PINGVELA_MCP_STATE ?? resolve(".pingvela-watch.json") };
}

async function loadState(path) {
  try { const state = JSON.parse(await readFile(path, "utf8")); return state && state.version === 1 && state.items ? state : { version: 1, items: {} }; }
  catch (error) { if (error.code === "ENOENT") return { version: 1, items: {} }; throw Error("Cannot read monitoring checkpoint"); }
}
async function saveState(path, state) {
  await mkdir(dirname(path), { recursive: true, mode: 0o700 });
  const temporary = `${path}.${randomUUID()}.tmp`;
  await writeFile(temporary, JSON.stringify(state), { mode: 0o600, flag: "wx" });
  await rename(temporary, path);
}

export async function pollOnce({ callTool, config }) {
  const state = await loadState(config.statePath);
  const key = hash(JSON.stringify([config.url || config.command, config.alias, config.terms, config.author ?? ""]));
  const saved = state.items[key] ?? { cursor: null, emitted: [], initialized: false };
  let cursor = saved.cursor;
  const initialized = saved.initialized === true || cursor !== null;
  const emitted = new Set(saved.emitted);
  const alerts = [];
  let pageCount = 0;
  for (;;) {
    const previous = cursor;
    const args = { alias: config.alias, terms: config.terms, take: config.take,
      ...(config.author && { author: config.author }),
      ...(cursor ? { after: cursor } : { fromLatest: !initialized }) };
    const result = await callTool("find_important", args);
    if (result?.isError) throw Error("find_important failed");
    const payload = JSON.parse(result.content?.[0]?.text ?? "{}");
    if (!Array.isArray(payload.messages) || !(payload.next === null || (Number.isSafeInteger(payload.next?.t) && Number.isSafeInteger(payload.next?.row))))
      throw Error("Invalid find_important response");
    pageCount++;
    for (const message of payload.messages) {
      if (!message?.cursor || !Number.isSafeInteger(message.cursor.t) || !Number.isSafeInteger(message.cursor.row) ||
          typeof message.id !== "string" || typeof message.body !== "string") throw Error("Invalid message response");
      const idHash = hash(`${message.cursor.t}:${message.cursor.row}:${message.id}`);
      if (!emitted.has(idHash)) {
        alerts.push({ type: "important_message", alias: config.alias, id: message.id, author: message.author,
          body: message.body, time: message.cursor.t, cursor: message.cursor });
        emitted.add(idHash);
      }
    }
    if (!payload.messages.length) { cursor = payload.next ?? cursor; break; }
    const last = payload.messages.at(-1).cursor;
    if (!cursorAfter(last, previous)) throw Error("MCP cursor did not advance");
    cursor = payload.next;
    if (!cursor || !cursorAfter(cursor, previous) || (cursor.t < last.t || (cursor.t === last.t && cursor.row < last.row)))
      throw Error("MCP next cursor did not advance");
    if (payload.messages.length < config.take) break;
    if (pageCount > 10000) throw Error("Catch-up exceeded the safe page limit");
  }
  const emittedList = [...emitted].slice(-256);
  state.items[key] = { cursor, emitted: emittedList, initialized: true };
  await saveState(config.statePath, state);
  return alerts;
}

async function connect(config) {
  if (config.command && config.url) throw Error("Use one connection, not both");
  if (!config.token) throw Error("Set PINGVELA_MCP_TOKEN in the environment");
  let transport;
  if (config.url) {
    const url = new URL(config.url);
    if (url.username || url.password || url.search || url.hash) throw Error("Use a plain MCP endpoint without credentials or query parameters");
    if (url.protocol !== "https:" && !(url.protocol === "http:" && ["localhost", "127.0.0.1", "[::1]"].includes(url.hostname)))
      throw Error("MCP URL must use HTTPS or localhost HTTP");
    transport = new StreamableHTTPClientTransport(url, { requestInit: { headers: { Authorization: `Bearer ${config.token}` } } });
  } else if (config.command) {
    transport = new StdioClientTransport({ command: config.command, args: [], env: { PINGVELA_MCP_TOKEN: config.token } });
  } else throw Error("Set PINGVELA_MCP_URL or PINGVELA_MCP_COMMAND");
  const client = new Client({ name: "pingvela-watch", version: "1.0.0" });
  await client.connect(transport);
  return client;
}

export async function run(config, { output = line => process.stdout.write(line + "\n"), stop = () => false } = {}) {
  const client = await connect(config);
  try {
    do {
      try {
        for (const alert of await pollOnce({ callTool: (name, args) => client.callTool({ name, arguments: args }), config }))
          output(JSON.stringify(alert));
      } catch {
        if (config.once) throw Error("Poll failed; checkpoint was not advanced");
        process.stderr.write("PingVela watch: poll failed; checkpoint was not advanced\n");
      }
      if (config.once || stop()) break;
      await sleep(config.intervalMs);
    } while (!stop());
  } finally { await client.close(); }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try { await run(parseWatchConfig()); }
  catch (error) {
    process.stderr.write("PingVela watch: check connection, access, chat alias and terms.\n"); process.exitCode = 1;
  }
}
