import type { Account, Person, AuthOp, AuthState, Source, Transport } from "../sdk/dist/index.js";
import type { TriCore, Store } from "../tricore/index.js";
import type { Server } from "node:http";
export * from "../sdk/dist/index.js";

export interface OutboxItem {
  requestId: string;
  key: string;
  text: string;
  reply?: string;
  state: "queued" | "sending" | "sent" | "uncertain" | "cancelled";
  createdAt: number;
  updatedAt: number;
}
export interface TextOutbox {
  enqueue(request: Pick<OutboxItem, "requestId" | "key" | "text" | "reply">): OutboxItem;
  list(): OutboxItem[];
  cancel(requestId: string): OutboxItem;
  resolve(requestId: string, delivered: boolean): OutboxItem;
  flush(): void;
  close(): void;
}
export type RuntimeCore = TriCore & { outbox: TextOutbox };
export interface HistoryOptions { source: Source; account: string; key: Buffer }
export function exportHistory(store: Store, options: HistoryOptions): Buffer;
export function restoreHistory(store: Store, archive: Buffer, options: HistoryOptions): { chats: number; messages: number };
export interface Runtime {
  people: {
    get(id:string): Person | undefined;
    list(): Person[];
    save(person: Omit<Person,"id"> & {id?:string}): Person;
    remove(id:string): void;
  };
  list(): Account[];
  create(source: Source): Promise<Account>;
  get(id: string): RuntimeCore | undefined;
  auth(id: string, op: AuthOp, fields?: Record<string, string>): Promise<AuthState>;
  remove(id: string): Promise<void>;
  close(): Promise<void>;
}
export interface Access { allowSend?: boolean }
export interface GatewayOptions extends Access { token: string }
export interface Grant { alias: string; account: string; key: string; send?: boolean; stats?: boolean; draft?: boolean; transcribe?: boolean }
export function openRuntime(config: { dir: string; masterKey: Buffer; pythonPath?: string; allowQueuedSend?: boolean }): Promise<Runtime>;
export function localTransport(core: TriCore, options?: Access): Transport;
export function accountTransport(runtime: Runtime, options?: Access): Transport;
export function createGateway(core: TriCore, options: GatewayOptions): Server;
export function createAccountGateway(runtime: Runtime, options: GatewayOptions): Server;
export function createMcpGateway(runtime: Runtime, options: GatewayOptions & {
  allowStats?: boolean;
  suggestDraft?(input: {messages: {author:string; body:string}[]; prompt:string}): string | Promise<string>;
  transcribeVoice?(input: {account:string; key:string; id:string; index:number; mimeType?:string}): string | Promise<string>;
  grants(): Grant[] | Promise<Grant[]>;
}): Server;
export type Wake = (signal: AbortSignal) => Promise<void>;
export function watchDevice(runtime:Runtime, options:{deviceId:string; wake:Wake; onError?:(error:unknown)=>void; intervalMs?:number}): ()=>void;
export function apnsWake(options:{topic:string; registration:string; sandbox?:boolean; providerToken():Promise<string>}): Wake;
export function fcmWake(options:{project:string; registration:string; accessToken():Promise<string>; fetch?:typeof globalThis.fetch}): Wake;
export interface BackupCounts { chats: number; messages: number; media: number }
export function exportHistoryFile(store: Store, file: string, options: HistoryOptions): BackupCounts;
export function restoreHistoryFile(store: Store, file: string, options: HistoryOptions): BackupCounts;
export function protectFile(input: string, output: string, key: Buffer): void;
export function unprotectFile(input: string, output: string, key: Buffer): void;
