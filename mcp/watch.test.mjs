import test from "node:test";
import assert from "node:assert/strict";
import { mkdtemp, readFile, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { parseWatchConfig, pollOnce } from "./watch.mjs";

const result = (messages, next) => ({ content: [{ type: "text", text: JSON.stringify({ alias: "demo", messages, next }) }] });
const msg = (id, row, body = `important ${id}`) => ({ id, author: "Kai", body, cursor: { t: 100, row } });

test("watch starts at latest and stores only an opaque subscription key and cursor", async () => {
  const dir = await mkdtemp(join(tmpdir(), "pingvela-watch-"));
  const statePath = join(dir, "state.json");
  const config = { url: "https://example.test/mcp", alias: "demo", terms: ["important"], statePath, take: 2 };
  try {
    const calls = [];
    const first = await pollOnce({ config, callTool: async (name, args) => {
      calls.push([name, args]); return result([], { t: 90, row: 4 });
    } });
    assert.deepEqual(first, []);
    assert.deepEqual(calls, [["find_important", { alias: "demo", terms: ["important"], take: 2, fromLatest: true }]]);
    const state = JSON.parse(await readFile(statePath, "utf8"));
    assert.equal(state.version, 1);
    assert.equal(Object.keys(state.items).length, 1);
    assert.deepEqual(Object.values(state.items)[0], { cursor: { t: 90, row: 4 }, emitted: [], initialized: true });
    assert.doesNotMatch(JSON.stringify(state), /important|demo|important 1/);
    assert.equal((await readFile(statePath)).toString().length > 0, true);
  } finally { await rm(dir, { recursive: true, force: true }); }
});

test("watch drains pages, emits each message once, and advances through no-match remainder", async () => {
  const dir = await mkdtemp(join(tmpdir(), "pingvela-watch-"));
  const statePath = join(dir, "state.json");
  const config = { url: "https://example.test/mcp", alias: "demo", terms: ["important"], statePath, take: 2 };
  try {
    await pollOnce({ config, callTool: async () => result([], { t: 10, row: 1 }) });
    const calls = [];
    const alerts = await pollOnce({ config, callTool: async (_name, args) => {
      calls.push(args);
      if (calls.length === 1) return result([msg("a", 2), msg("b", 3)], { t: 100, row: 3 });
      if (calls.length === 2) return result([msg("c", 4)], { t: 120, row: 8 });
      throw Error("should stop after short page");
    } });
    assert.deepEqual(alerts.map(x => x.id), ["a", "b", "c"]);
    assert.deepEqual(calls.map(x => x.after), [{ t: 10, row: 1 }, { t: 100, row: 3 }]);
    const repeated = await pollOnce({ config, callTool: async (_name, args) => {
      assert.deepEqual(args.after, { t: 120, row: 8 });
      return result([], { t: 120, row: 8 });
    } });
    assert.deepEqual(repeated, []);
  } finally { await rm(dir, { recursive: true, force: true }); }
});

test("an initially empty chat is initialized so the first future message is not skipped", async () => {
  const dir = await mkdtemp(join(tmpdir(), "pingvela-watch-"));
  const statePath = join(dir, "state.json");
  const config = { url: "https://example.test/mcp", alias: "demo", terms: ["important"], statePath, take: 10 };
  try {
    await pollOnce({ config, callTool: async (_name, args) => {
      assert.equal(args.fromLatest, true);
      return result([], null);
    } });
    const alerts = await pollOnce({ config, callTool: async (_name, args) => {
      assert.equal(args.fromLatest, false);
      return result([msg("first", 1)], { t: 100, row: 1 });
    } });
    assert.deepEqual(alerts.map(x => x.id), ["first"]);
  } finally { await rm(dir, { recursive: true, force: true }); }
});

test("failed poll does not advance its checkpoint and config bounds are enforced", async () => {
  const dir = await mkdtemp(join(tmpdir(), "pingvela-watch-"));
  const statePath = join(dir, "state.json");
  const config = { command: "/Applications/PingVelaMCP", alias: "demo", terms: ["needle"], statePath, take: 3 };
  try {
    await pollOnce({ config, callTool: async () => result([], { t: 40, row: 4 }) });
    const before = await readFile(statePath, "utf8");
    await assert.rejects(pollOnce({ config, callTool: async () => { throw Error("offline"); } }));
    assert.equal(await readFile(statePath, "utf8"), before);
    assert.throws(() => parseWatchConfig({ PINGVELA_MCP_ALIAS: "demo", PINGVELA_MCP_TERMS: "x", PINGVELA_MCP_INTERVAL_MS: "99" }, []), /Interval/);
  } finally { await rm(dir, { recursive: true, force: true }); }
});
