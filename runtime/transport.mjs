import { fork } from "node:child_process";
import { fileURLToPath } from "node:url";

const entry = fileURLToPath(new URL("./adapter-process.cjs", import.meta.url));

export function launchAdapter(config) {
  const env = Object.fromEntries(
    Object.entries(process.env).filter(([name]) => !name.toUpperCase().startsWith("PINGVELA_")),
  );
  const child = fork(entry, [], {
    env,
    execArgv: [],
    stdio: ["ignore", "ignore", "ignore", "ipc"],
    serialization: "advanced",
  });
  let sequence = 0;
  let closed = false;
  let stop;
  const pending = new Map();
  const fail = () => {
    for (const complete of pending.values()) complete({ failed: true });
  };
  const exited = new Promise((resolve) => {
    child.once("close", () => {
      closed = true;
      fail();
      resolve();
    });
  });
  child.on("error", fail);
  child.on("message", (message) => pending.get(message.id)?.(message));

  function request(op, args, timeout) {
    return new Promise((resolve, reject) => {
      if (closed || stop || !child.connected || pending.size >= 32) {
        reject(Error("Adapter unavailable"));
        return;
      }
      const id = ++sequence;
      const timer = setTimeout(() => {
        pending.get(id)?.({ failed: true });
        void close();
      }, timeout);
      const complete = ({ failed, result }) => {
        clearTimeout(timer);
        pending.delete(id);
        if (failed) reject(Error("Adapter unavailable"));
        else resolve(result);
      };
      pending.set(id, complete);
      child.send({ id, op, args, deadline: Date.now() + timeout }, (error) => {
        if (error) pending.get(id)?.({ failed: true });
      });
    });
  }

  function close() {
    stop ??= (async () => {
      if (closed) return;
      fail();
      const terminate = setTimeout(() => child.kill("SIGKILL"), 3000);
      if (child.connected) child.send({ op: "close" }, () => {});
      else child.kill();
      await exited;
      clearTimeout(terminate);
    })();
    return stop;
  }

  const ready = request("init", [config], 15000);
  ready.catch(() => close());
  return {
    get closed() { return closed || Boolean(stop); },
    async call(op, ...args) {
      await ready;
      const slow = op === "action" || (op === "command" && args[1]?.op === "sendAlbum");
      return request(op, args, slow ? 90000 : 30000);
    },
    close,
  };
}
