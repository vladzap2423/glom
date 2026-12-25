export interface Chat {
  key: string;
  source: string;
  account: string;
  id: string;
  title: string;
  nickname: string | null;
  unread: number | null;
  hasGap: boolean;
  lastId: string | null;
  lastTime: number | null;
  preview: string | null;
}

export interface Cursor { t: number; row: number }
export interface Attachment {
  mimeType?: string;
  index: number;
  kind: "photo" | "document" | "audio" | "voice" | "video" | "sticker";
  name: string;
  size: number | null;
  duration: number;
}
export interface Message {
  key: string;
  id: string;
  time: number;
  author: string;
  body: string;
  cursor: Cursor;
  files: Attachment[];
  reply: string | null;
  reactions: { emoji: string; count: number }[];
  quote?: { author: string; body: string };
}
export type Match = Pick<Message, "key" | "id" | "time" | "author" | "body">
  & Pick<Chat, "source" | "account" | "title">;

export type Source = "Telegram" | "WhatsApp" | "MAX";
export interface Account { id: string; source: Source }
export interface AuthState {
  source?: Source;
  canQr?: boolean;
  note?: string;
  error?: string;
  wait?: boolean;
  qr?: string;
  step?: string;
  fields?: Array<{ id: string; label: string; optional?: boolean }>;
}
export type AuthOp = "begin" | "answer" | "poll" | "forget";
export type MediaKind = Attachment["kind"] | "animation";
export interface Change { cursor: string; changed: boolean }
export type Command =
  | { op: "edit"; id: string; text: string }
  | { op: "pin" | "deleteMessage"; id: string }
  | { op: "forward"; id: string; to: string }
  | { op: "typing" }
  | { op: "sendLocation"; latitude: number; longitude: number }
  | { op: "sendContact"; name: string; phone: string }
  | { op: "sendAlbum"; files: Array<{ name: string; base64: string }> };
export interface QueuedMessage {
  requestId: string; key: string; text: string; reply?: string;
  state: "queued" | "sending" | "sent" | "uncertain" | "cancelled";
  createdAt: number; updatedAt: number; messageId?: string;
}
export interface Channel { account: string; key: string }
export interface Person { id: string; name: string; channels: Channel[] }
export interface Proposal extends Channel {
  id: string; alias: string; text: string; reply?: string; expires: number;
}
export interface Device { id:string; name:string; account:string; writable:boolean; expires:number }
export interface Operations {
  devices: { input: {}; output: Device[] };
  issueDevice: { input: Omit<Device,"id">; output: Device & {token:string} };
  revokeDevice: { input: {id:string}; output: {ok:true} };
  proposals: { input: {}; output: Proposal[] };
  decide: { input: { id: string; approve: boolean }; output: { note: string } };
  people: { input: {}; output: Person[] };
  savePerson: { input: Omit<Person,"id"> & { id?: string }; output: Person };
  removePerson: { input: { id: string }; output: { ok: true } };
  timeline: { input: { id: string; take?: number; before?: Cursor & { channel: number } }; output: (Message & { account: string; channel: number })[] };
  command: { input: { key: string; request: Command }; output: { note: string } };
  capabilities: { input: { key: string }; output: Command["op"][] };
  draft: { input: { key: string }; output: { text: string } };
  saveDraft: { input: { key: string; text: string }; output: { text: string } };
  enqueue: { input: Pick<QueuedMessage,"requestId"|"key"|"text"|"reply">; output: QueuedMessage };
  outbox: { input: {}; output: QueuedMessage[] };
  cancelQueued: { input: { requestId: string }; output: QueuedMessage };
  resolveQueued: { input: { requestId: string; delivered: boolean }; output: QueuedMessage };
  changes: { input: { since?: string; waitMs?: number }; output: Change };
  avatar: { input: { key: string }; output: { base64: string } };
  download: { input: { key: string; id: string; index?: number }; output: { base64: string } };
  upload: { input: { key: string; name: string; base64: string; kind?: MediaKind; duration?: number; caption?: string; reply?: string }; output: { note: string } };
  list: { input: {}; output: Account[] };
  create: { input: { source: Source }; output: Account };
  auth: { input: { op: AuthOp; fields?: Record<string, string> }; output: AuthState };
  remove: { input: {}; output: { ok: true } };
  markRead: { input: { key: string; lastId: string | null; remote?: boolean }; output: { ok: true } };
  react: { input: { key: string; id: string; emoji: string }; output: { note: string } };
  chats: {
    input: { source?: string; unread?: boolean; query?: string; take?: number; offset?: number };
    output: Chat[];
  };
  messages: {
    input: { key: string; before?: Cursor; fileKind?: Attachment["kind"] | "any"; query?: string; take?: number };
    output: Message[];
  };
  search: { input: { query: string; take?: number }; output: Match[] };
  status: { input: {}; output: { source: string; label: string; time: number | null }[] };
  send: { input: { key: string; text: string; reply?: string }; output: { note: string; id?: string; receipt?: "submitted" | "accepted" } };
}
export type Transport = <K extends keyof Operations>(
  operation: K, input: Operations[K]["input"], accountId?: string
) => Promise<Operations[K]["output"]>;

export class PingVelaAccounts {
  constructor(private readonly request: Transport) {}
  devices() { return this.request("devices", {}); }
  issueDevice(options: Operations["issueDevice"]["input"]) { return this.request("issueDevice", options); }
  revokeDevice(id: string) { return this.request("revokeDevice", {id}); }
  proposals() { return this.request("proposals", {}); }
  decide(id: string, approve: boolean) { return this.request("decide", { id, approve }); }
  people() { return this.request("people", {}); }
  savePerson(person: Operations["savePerson"]["input"]) { return this.request("savePerson", person); }
  removePerson(id: string) { return this.request("removePerson", { id }); }
  timeline(options: Operations["timeline"]["input"]) { return this.request("timeline", options); }
  list() { return this.request("list", {}); }
  create(source: Source) { return this.request("create", { source }); }
  account(id: string) {
    if (!/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(id))
      throw new PingVelaError("INVALID_ACCOUNT");
    return new PingVela((op, input) => this.request(op, input, id.toLowerCase()));
  }
}

export class PingVela {
  constructor(private readonly request: Transport) {}
  capabilities(key: string) { return this.request("capabilities", { key }); }
  command(key: string, request: Command) { return this.request("command", { key, request }); }
  draft(key: string) { return this.request("draft", { key }); }
  saveDraft(key: string, text: string) { return this.request("saveDraft", { key, text }); }
  enqueue(message: Operations["enqueue"]["input"]) { return this.request("enqueue", message); }
  outbox() { return this.request("outbox", {}); }
  cancelQueued(requestId: string) { return this.request("cancelQueued", { requestId }); }
  resolveQueued(requestId: string, delivered: boolean) { return this.request("resolveQueued", { requestId, delivered }); }
  auth(op: AuthOp = "begin", fields: Record<string, string> = {}) {
    return this.request("auth", { op, fields });
  }
  remove() { return this.request("remove", {}); }
  changes(options: Operations["changes"]["input"] = {}) { return this.request("changes", options); }
  avatar(key: string) { return this.request("avatar", { key }); }
  download(key: string, id: string, index = 0) { return this.request("download", { key, id, index }); }
  upload(file: Operations["upload"]["input"]) { return this.request("upload", file); }
  markRead(key: string, lastId: string | null, remote = false) {
    return this.request("markRead", { key, lastId, remote });
  }
  react(key: string, id: string, emoji: string) {
    return this.request("react", { key, id, emoji });
  }
  chats(options: Operations["chats"]["input"] = {}) {
    return this.request("chats", options);
  }
  messages(key: string, options: Omit<Operations["messages"]["input"], "key"> = {}) {
    return this.request("messages", { ...options, key });
  }
  search(query: string, options: { take?: number } = {}) {
    return this.request("search", { ...options, query });
  }
  status() { return this.request("status", {}); }
  send(message: Operations["send"]["input"]) { return this.request("send", message); }
}

export class PingVelaError extends Error {
  constructor(readonly code: string, readonly status = 0) {
    super(code);
    this.name = "PingVelaError";
  }
}

export interface HttpOptions {
  baseUrl: string;
  token: string;
  fetch?: typeof globalThis.fetch;
  timeoutMs?: number;
}

export function httpTransport({ baseUrl, token, fetch: fetcher = globalThis.fetch,
  timeoutMs = 30000 }: HttpOptions): Transport {
  const url = new URL(baseUrl);
  const local = ["127.0.0.1", "localhost", "[::1]"].includes(url.hostname);
  if ((url.protocol !== "https:" && !(local && url.protocol === "http:")) ||
      url.username || url.password || url.search || url.hash ||
      !token.trim() || !Number.isSafeInteger(timeoutMs) || timeoutMs <= 0 ||
      timeoutMs > 2147483647) {
    throw new PingVelaError("INVALID_CONFIG");
  }
  const base = url.href.replace(/\/+$/, "");
  return async (operation, input, accountId) => {
    const prefix = accountId ? "accounts/" + encodeURIComponent(accountId) + "/"
      : ["create","list","devices","issueDevice","revokeDevice","proposals","decide","people","savePerson","removePerson","timeline"].includes(operation) ? "accounts/" : "";
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), timeoutMs);
    try {
      const response = await fetcher(base + "/v1/" + prefix + operation, {
        method: "POST",
        headers: { Authorization: "Bearer " + token, "Content-Type": "application/json" },
        credentials: "omit",
        redirect: "error",
        signal: controller.signal,
        body: JSON.stringify(input),
      });
      const result = await response.json().catch(() => null);
      if (!response.ok) {
        throw new PingVelaError(typeof result?.error === "string" ? result.error : "HTTP_ERROR", response.status);
      }
      const value = result?.data;
      const valid = operation === "changes" ? typeof value?.cursor === "string" && typeof value.changed === "boolean"
        : operation === "avatar" || operation === "download" ? typeof value?.base64 === "string"
        : operation === "savePerson" ? typeof value?.id === "string" && Array.isArray(value.channels)
        : operation === "issueDevice" ? typeof value?.token === "string" && typeof value.id === "string"
        : operation === "revokeDevice" || operation === "removePerson" ? value?.ok === true
        : operation === "draft" || operation === "saveDraft" ? typeof value?.text === "string"
        : ["enqueue","cancelQueued","resolveQueued"].includes(operation) ? typeof value?.requestId === "string" && typeof value.state === "string"
        : operation === "decide" || operation === "command" || operation === "send" || operation === "upload" || operation === "react" ? typeof value?.note === "string"
        : operation === "remove" || operation === "markRead" ? value?.ok === true
        : operation === "create" ? typeof value?.id === "string" && typeof value.source === "string"
        : operation === "auth" ? !!value && typeof value === "object" && !Array.isArray(value)
        : Array.isArray(value);
      if (!valid)
        throw new PingVelaError("INVALID_RESPONSE", response.status);
      return result.data;
    } catch (error) {
      if (controller.signal.aborted) throw new PingVelaError("TIMEOUT");
      if (error instanceof PingVelaError) throw error;
      throw new PingVelaError("NETWORK_ERROR");
    } finally {
      clearTimeout(timer);
    }
  };
}


/** Decode an avatar, image, audio track or other attachment for a native player or Blob. */
export function mediaBytes({ base64 }: { base64: string }): Uint8Array {
  const raw = atob(base64);
  const bytes = new Uint8Array(raw.length);
  for (let i = 0; i < raw.length; i++) bytes[i] = raw.charCodeAt(i);
  return bytes;
}

export function mediaBase64(bytes: Uint8Array): string {
  if (bytes.length > 24 * 1024 * 1024) throw new PingVelaError("TOO_LARGE", 413);
  const parts: string[] = [];
  for (let i = 0; i < bytes.length; i += 16384)
    parts.push(String.fromCharCode(...bytes.subarray(i, i + 16384)));
  return btoa(parts.join(""));
}
