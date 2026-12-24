const { Worker } = require("node:worker_threads");
module.exports = function pages(mode, root, key) {
  let thread,
    seq = 0,
    closed = false;
  const pending = new Map();
  function start() {
    const worker = (thread = new Worker(require.resolve("./reader.cjs"), {
      workerData: { mode, root, key },
    }));
    worker.on("message", (m) => {
      pending.get(m.id)?.(m);
    });
    worker.on("error", () => worker.terminate());
    worker.once("exit", () => {
      if (worker !== thread) return;
      thread = null;
      for (const end of pending.values()) end({ failed: true });
    });
  }
  return {
    read(op, p) {
      return new Promise((resolve, reject) => {
        if (closed || pending.size >= 8) throw Error("Reader busy");
        if (!thread) start();
        const id = ++seq;
        pending.set(id, (m) => {
          pending.delete(id);
          m.failed ? reject(Error("Read failed")) : resolve(m.result);
        });
        thread.postMessage({ id, op, p });
      });
    },
    async close() {
      closed = true;
      await thread?.terminate();
    },
  };
};
