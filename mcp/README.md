# Optional MCP tools

Configure these through `createMcpGateway(runtime, options)`. Each tool requires both host opt-in and explicit permission on the relevant grant. Policy is read for every request. Pending draft and transcription results are withheld if access is revoked before they finish.

| Tool | Host opt-in | Grant flag |
| --- | --- | --- |
| `chat_stats` | `allowStats: true` | `stats: true` |
| `suggest_draft` | `suggestDraft(input)` callback | `draft: true` |
| `transcribe_voice` | `transcribeVoice(input)` callback | `transcribe: true` |

`chat_stats` counts local messages in a chat. Optional `since` and `until` are Unix milliseconds and delimit an inclusive start and exclusive end. The tool returns the message counts and first and last message timestamps in that interval.

`suggestDraft({ messages, prompt })` receives up to 20 messages in chronological order, with only bounded author and body fields. Return a string up to 4,000 characters for preview. Keep the callback local and treat chat text as untrusted. The tool does not write drafts or propose delivery.

`transcribeVoice({ account, key, id, index, mimeType? })` receives the verified reference for a voice attachment in the granted chat. Resolve only bytes already available locally and return a transcript up to 20,000 characters. The tool never calls a provider to download media.

## Default read tools

All three tools below are available for granted chats without additional flags. They are read-only and never mark a remote or local chat as read.

- `check_new_messages({ alias, after?, fromLatest=true, take=20 })` returns `{ alias, messages, next }`. `after` is an exclusive `{t,row}` cursor in UTC Unix milliseconds and local SQLite row order; it safely handles timestamp ties. With no cursor, the default begins at the current latest message. Set `fromLatest:false` to read from the beginning. Messages arrive oldest first, up to 50. `next` is the last returned cursor or the starting cursor when no messages were returned.
- `find_important({ alias, terms, after?, fromLatest=false, author?, take=20 })` searches incoming messages for any supplied phrase (case insensitive). Optional author is an exact display-name match. `after` is exclusive. No cursor starts at the beginning unless `fromLatest:true`, which starts at current latest. It returns matching messages oldest first. When there are no more matches in the scanned history, `next` advances to the latest local message so a polling agent need not repeatedly scan non-matches; if the result limit is reached while more matches remain, `next` is the last returned match.
- `list_groups({ take=50 })` lists granted chats explicitly marked with `group:true` in `grants.json` and chats identified as WhatsApp groups by their adapter group identifier. The tool does not guess whether other services' chats are groups.

Add the optional boolean `group` to a grant when the app or owner can identify a group that the adapter does not expose with a group identifier. It is an informational classification and does not expand the grant's access.

For a local JSON-lines monitor that consumes `find_important`, see [WATCH.md](./WATCH.md). It starts at the latest message on first run, checkpoints locally, and makes no external calls.
