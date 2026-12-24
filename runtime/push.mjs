import { connect } from "node:http2";

// Pushes only wake an application. Fetch private content using the device's
// authenticated account transport after the OS grants execution time.
export function fcmWake({ project, registration, accessToken, fetch: post = globalThis.fetch }) {
  if (!/^[a-z0-9-]{1,63}$/.test(project) || !registration || typeof accessToken !== "function")
    throw TypeError("Invalid FCM config");
  const url = "https://fcm.googleapis.com/v1/projects/"+project+"/messages:send";
  const body = JSON.stringify({ message: { token: registration,
    android: { collapse_key: "pingvela", priority:"NORMAL", ttl:"300s" },
    data: { pingvela:"sync" } } });
  return async signal => {
    const token = await accessToken();
    signal.throwIfAborted();
    const response = await post(url,{ method:"POST",redirect:"error",signal,
      headers: {authorization:"Bearer "+token, "content-type":"application/json"},body });
    await response.body?.cancel();
    if (!response.ok) throw Error("FCM returned "+response.status);
  };
}

export function apnsWake({ topic, registration, providerToken, sandbox = false }, dial = connect) {
  if (!/^[A-Za-z0-9.-]{1,255}$/.test(topic) || !/^[a-f0-9]{32,512}$/i.test(registration) ||
      typeof providerToken !== "function") throw TypeError("Invalid APNs config");
  const origin = sandbox ? "https://api.sandbox.push.apple.com" : "https://api.push.apple.com";
  return async signal => {
    const authorization = "bearer "+await providerToken();
    signal.throwIfAborted();
    const client = dial(origin);
    try {
      await new Promise((resolve,reject)=>{
        client.once("error",reject);
        const req = client.request({
          ":method":"POST",":path":"/3/device/"+registration,
          authorization, "apns-topic":topic, "apns-push-type":"background",
          "apns-priority":"5", "apns-collapse-id":"pingvela",
        },{signal});
        req.once("error",reject);
        req.once("response",headers=>{
          const status = headers[":status"];
          if (status===200) resolve();
          else reject(Error("APNs returned "+status));
        });
        req.once("close",()=>reject(Error("APNs closed")));
        req.end(JSON.stringify({aps:{"content-available":1}}));
      });
    } finally { client.destroy(); }
  };
}

export function watchDevice(runtime, { deviceId, wake, onError = ()=>{}, intervalMs = 60000 }) {
  if (typeof wake!=="function" || !Number.isSafeInteger(intervalMs) || intervalMs<1000 || intervalMs>3600000)
    throw TypeError("Invalid push config");
  const device = () => runtime.devices.list().find(d=>d.id===deviceId);
  const grant = device();
  const core = grant && runtime.get(grant.account);
  if (!core) throw Error("Device unavailable");
  const latest = core.store.db.prepare("select coalesce(max(rowid),0) as n from msgs");
  let previous = latest.get().n;
  let active;
  const close = ()=>{
    clearInterval(timer);
    active?.abort();
  };
  const timer = setInterval(async ()=>{
    try {
      if (runtime.get(grant.account)!==core || !device()) return close();
      if (active) return;
      const n = latest.get().n;
      const old = previous;
      previous = n;
      if (n<=old || !core.store.all("select 1 from msgs m join chats c using(k) where m.rowid>? and m.author<>'Вы' limit 1",old).length) return;
      active = new AbortController();
      try { await wake(AbortSignal.any([active.signal,AbortSignal.timeout(15000)])); }
      finally { active = undefined; }
    } catch (error) {
      try { onError(error); } catch { /* isolate subscriber */ }
    }
  },intervalMs);
  timer.unref();
  return close;
}
