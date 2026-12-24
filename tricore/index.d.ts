export type Mode = "live" | "demo";
export type ChatRef = { k: string; s: string; a: string; id: string };
export type Chat = ChatRef & {
  title: string;
  n: number | null;
  allowed: number;
  gap: number;
  lastId: string | null;
  lastTime: number | null;
  preview: string | null;
};
export type Cursor = { row: number; t: number };
export type Attachment = {
  index: number;
  kind: "photo" | "document" | "audio" | "voice" | "video" | "sticker";
  name: string;
  mimeType?: string;
  size: number | null;
  duration: number;
};
export type Metadata = {
  files: Attachment[];
  reply: string | null;
  reactions: { emoji: string; count: number }[];
  quote?: { author: string; body: string };
};
export type Action = "avatar" | "react" | "upload" | "download";
export type ActionParams = {
  k: string;
  id?: string;
  index?: number;
  emoji?: string;
  file?: string;
  kind?: Attachment["kind"] | "animation";
  duration?: number;
  caption?: string;
  reply?: string;
};
export type ActionResult = Uint8Array | { note: string };
export type Diagnostic = {
  source: string;
  label: string;
  lastSuccess: number | null;
  chats: number;
  gaps: number;
  messages: number;
};
export type Message = Cursor &
  Metadata & {
    k: string;
    id: string;
    author: string;
    body: string;
  };
export type Status = { s: string; label: string; t: number | null };
export type AuthOp = "begin" | "answer" | "poll" | "forget";
export type AuthState = {
  canQr?: boolean;
  note?: string;
  error?: string;
  wait?: boolean;
  qr?: string;
  step?: string;
  fields?: Array<{ id: string; label: string; optional?: boolean }>;
};
export interface Adapter {
  command?(chat: ChatRef, request: Record<string,unknown>): Promise<{note:string}>;
  action?(
    chat: ChatRef,
    request: Omit<ActionParams, "k" | "reply" | "id"> & {
      op: Action;
      id?: string | null;
    },
  ): Promise<ActionResult>;
  call(op: AuthOp, fields: Record<string, string>): Promise<AuthState>;
  markRead?(chat: ChatRef & { lastId: string | null }): Promise<unknown>;
  deleteChat?(chat: ChatRef & { lastId: string | null }): Promise<unknown>;
  send?(
    chat: ChatRef,
    body: { text: string; replyToMessageID?: string },
  ): Promise<{ note: string }>;
  close(): void | Promise<void>;
}
export interface Store {
  mode: Mode;
  db: { close(): void; exec(sql: string): void };
  all(sql: string, ...args: unknown[]): Record<string, unknown>[];
  run(sql: string, ...args: unknown[]): { changes: number | bigint };
  chat(
    source: string,
    account: string,
    id: string,
    title: string,
    n?: number | null,
  ): string;
  msg(
    k: string,
    id: string,
    t: number,
    author: string,
    body: string,
    meta?: Partial<Metadata>,
  ): void;
  reaction(
    k: string,
    id: string,
    actor: string,
    emoji: string,
    t: number,
  ): void;
  dir: string;
  status(source: string, label: string, t?: number | null): void;
}
export function keyOf(source: string, account: string, chat: string): string;
export function openStore(mode: Mode, readOnly?: boolean, dir?: string, encryption?: { key: import("node:buffer").Buffer; migrate?: boolean }): Store;
export class TriCore {
  constructor(store: Store, options?: { readOnly?: boolean });
  readonly store: Store;
  readonly readOnly: boolean;
  register(source: string, adapter: Adapter): this;
  sources(): Array<{ source: string; send: boolean }>;
  auth(
    source: string,
    op?: AuthOp,
    fields?: Record<string, string>,
  ): Promise<AuthState & { source: string }>;
  status(): Status[];
  diagnostics(): Diagnostic[];
  capabilities(k:string): string[];
  command(k:string, request: Record<string, unknown> & {op:string}): Promise<{note:string}>;
  action(op: Action, request: ActionParams): Promise<ActionResult>;
  backup(dir: string): { file: string; messages: number };
  chats(options?: {
    source?: string | null;
    unread?: boolean;
    query?: string;
    take?: number;
    offset?: number;
  }): Chat[];
  messages(
    k: string,
    options?: { before?: Cursor | null; fileKind?: Attachment["kind"] | "any"; query?: string; take?: number },
  ): Message[];
  search(
    query: string,
    options?: { take?: number },
  ): Array<
    Omit<Message, "row" | keyof Metadata> & {
      s: string;
      a: string;
      title: string;
    }
  >;
  manage(
    op: "markRead" | "deleteChat",
    params: { k: string; lastId: string | null; remote?: boolean },
  ): Promise<{ ok: true }>;
  allow(k: string, value: boolean): void;
  send(message: {
    k: string;
    text: string;
    reply?: string;
  }): Promise<{ note: string }>;
  close(): Promise<void>;
}
