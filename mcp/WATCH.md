# Local important-message monitor

`watch.mjs` polls the granted-chat `find_important` MCP tool and writes one JSON object per alert to stdout. It does not send messages or call any external analysis service. A local bot can read those JSON lines and analyze the message text on the same machine.

## Configure a connection

Use either an HTTPS MCP endpoint or an installed local stdio helper. Plain HTTP is supported only on localhost. In zsh, enter the token at the hidden prompt to keep it out of the command history. Run `unset PINGVELA_MCP_TOKEN` when you finish.

```sh
export PINGVELA_MCP_URL=https://your.domain/mcp
# For the installed Mac app, replace the line above with the following
# export PINGVELA_MCP_COMMAND="$HOME/Applications/PingVela.app/Contents/MacOS/PingVelaMCP"
read -rs "PINGVELA_MCP_TOKEN?MCP token: "
export PINGVELA_MCP_TOKEN
```

The stdio helper is launched with no command-line arguments and receives only `PINGVELA_MCP_TOKEN` in its environment. Its local app integration must still enforce the owner's current per-chat grants.

## Select a chat and phrases

```sh
export PINGVELA_MCP_ALIAS=family
export PINGVELA_MCP_TERMS='appointment,urgent,flight change'
export PINGVELA_MCP_AUTHOR='Alex' # optional exact display-name filter
export PINGVELA_MCP_STATE="$HOME/.local/state/pingvela/watch.json"
node mcp/watch.mjs --once
```

Without `--once`, it polls continuously. `PINGVELA_MCP_INTERVAL_MS` defaults to 10 seconds and is bounded from 1 second to 1 hour. `PINGVELA_MCP_WATCH_TAKE` defaults to 50 and accepts 1–50. The CLI options `--alias=`, `--terms=`, `--author=`, `--interval=`, `--take=`, `--state=`, and `--once` can override these settings. Terms are comma-separated phrases; a message matches when any phrase appears. The server searches incoming messages only. The optional author is an exact display-name match.

The first successful poll starts from the latest local message so old history does not trigger alerts. Even an empty chat is recorded as initialized, so its first later message is checked instead of being silently treated as an old baseline. It drains subsequent result pages and stores a checkpoint for the server, alias, terms, and author. The checkpoint file contains only opaque hashes, cursors, and hashes of recently alerted message identifiers; it does not store message bodies or phrase text. Restrict its file permissions because it can reveal the polling cursor. Do not put credentials in the checkpoint path or command line.

Each alert is one JSON line, for example:

```json
{"type":"important_message","alias":"family","id":"msg-123","author":"Alex","body":"The appointment moved to 3 PM","time":1766000000000,"cursor":{"t":1766000000000,"row":812}}
```

If a poll fails, the checkpoint is not advanced and the next poll can retry. Errors go to stderr. Keep stdout connected to the local bot's input; this tool does not post alerts to chat or other services.
