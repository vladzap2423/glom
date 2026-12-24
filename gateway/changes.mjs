import { randomUUID } from "node:crypto";
import { PingVelaError } from "@pingvela/sdk";

// data_version sees adapter-process commits, total_changes sees this connection.
// The nonce invalidates cursors on reopen. Only active subscribers incur polling.
const feeds = new WeakMap();
function createFeed(core) {
  const nonce = randomUUID();
  const version = core.store.db.prepare("select * from pragma_data_version, (select total_changes() as local)");
  const pending = new Set();
  let interval;
  function cursor() {
    const row = version.get();
    return nonce + ":" + row.data_version + ":" + row.local;
  }
  function check() {
    let next;
    try { next = cursor(); } catch { /* closed slot */ }
    for (const listener of pending) listener(next);
  }
  return ({ since, waitMs = 0 }, signal) => {
    const current = cursor();
    if (since !== current || !waitMs) return { cursor: current, changed: since !== current };
    if (pending.size >= 128) throw new PingVelaError("TOO_MANY_WAITERS", 429);
    return new Promise((resolve, reject) => {
      const abort = () => finish(undefined);
      const timeout = setTimeout(() => check(), waitMs);
      const deadline = performance.now() + waitMs;
      function finish(next) {
        pending.delete(listener);
        signal?.removeEventListener("abort", abort);
        clearTimeout(timeout);
        if (!pending.size) { clearInterval(interval); interval = undefined; }
        if (!next) reject(new PingVelaError("WATCH_CLOSED", 409));
        else resolve({ cursor: next, changed: next !== since });
      }
      function listener(next) {
        if (next !== since || performance.now() >= deadline) finish(next);
      }
      pending.add(listener);
      interval ??= setInterval(check, 125);
      signal?.addEventListener("abort", abort, { once: true });
      if (signal?.aborted) abort();
    });
  };
}

export function changes(core, input, signal) {
  if (!feeds.has(core)) feeds.set(core, createFeed(core));
  return feeds.get(core)(input, signal);
}

export async function watchRequest(res, request) {
  const controller = new AbortController();
  const stop = () => controller.abort();
  res.once("close", stop);
  try { return await request(controller.signal); }
  finally { res.off("close", stop); }
}
