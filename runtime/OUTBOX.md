# Text outbox

Create one outbox per writable TriCore store, owned by a single runtime process.

```js
import { createOutbox } from "./outbox.mjs";

const outbox = createOutbox(core, {
  isReady: () => adapterIsOnline(), // synchronous boolean for this store
});
outbox.enqueue({ requestId: crypto.randomUUID(), key: chatKey, text: "Hello" });
outbox.flush(); // optional, dispatches without waiting for network
const entries = outbox.list();
// Before closing the core or forgetting its data:
outbox.close();
await core.close();
```

The SQLite table lives in the store's database. Repeating a request ID with the
same payload returns its existing entry. A different payload with the same ID
throws. Generate and retain the ID before submitting so a repeated submission
uses the same ID. Entries include the message text and should be treated as
private data.

The unreferenced interval checks readiness every second. Options `intervalMs`
and `timeoutMs` override the interval and the 30-second send deadline. A
readiness callback that throws or returns anything other than true leaves
messages queued. Ensure it reflects the actual adapter connection. Call
`flush()` when readiness changes to dispatch promptly.

States are `queued`, `sending`, `sent`, `uncertain`, and `cancelled`.
Cancellation only changes queued entries. A timeout, send error, shutdown
during a send, or recovery of an interrupted send leaves delivery uncertain.
Such entries are never automatically retried. After checking delivery with the
recipient or provider, call `resolve(requestId, true)` for delivered or
`resolve(requestId, false)` for not delivered. The latter closes the entry as
cancelled. A deliberate new submission requires a new request ID. A late
response cannot overwrite a manual resolution.

The outbox stores message bodies locally and does not emit logs. Closing stops
the interval and marks outstanding sends uncertain. Closing cannot retract a
message already handed to the adapter. Close the outbox before closing or
clearing its store. This design assumes exclusive ownership of the store
because startup treats all persisted sending entries as interrupted.
