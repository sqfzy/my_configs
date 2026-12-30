# AGY Sessions MCP

Control local Antigravity (AGY) conversations from Codex through AGY's official
Agent Client Protocol (ACP). This complements AGY's existing `codex-sessions`
MCP tools: either agent can assign work to the other and read its result.

The service listens on `http://127.0.0.1:4327/mcp` using Streamable HTTP. A single
ACP connection belongs to the service process, so closing a Codex session or
MCP connection does not cancel an AGY task. AGY uses its existing local login;
the MCP configuration contains no credentials.

## Use From Codex

Start a new Codex session after registering the MCP, then ask, for example:

> Create an AGY session in /Users/sqfzy/work_space/my_configs, ask it to review
> the README without editing anything, and read its result when it finishes.

| Tool | Purpose |
| --- | --- |
| `agy_list_sessions` | List conversations; filter by `search` (title substring) or `cwd` |
| `agy_read_session` | Load and page conversation events using `session_id`, `offset`, `limit` |
| `agy_create_session` | Create an empty conversation in `cwd`; optionally select `model` and `mode` |
| `agy_send_message` | Send a task to `session_id` and return immediately |
| `agy_get_status` | Read execution status, assistant output, errors and pending permissions |
| `agy_respond_permission` | Respond to a pending request using its `request_id` and an offered `option_id` |
| `agy_cancel` | Request cancellation of an active task |

Creation returns the available model and mode IDs. Omitting them uses AGY's
defaults. If setting a requested option fails, the result includes the created
`session_id` and `configuration_error`; correct that configuration before sending
work rather than creating another conversation.

After sending, poll status until `completed`, `failed`, or `cancelled`. For
completed requests, inspect `result.stopReason`: `end_turn` indicates a normal
completion. `waiting_for_permission` includes the tool request and choices;
respond only within the user's authorization. The bridge does not enable
`--dangerously-skip-permissions`. `assistant_output` contains text from the
latest prompt managed by this service. Cancellation is asynchronous and does
not undo file changes.

History uses ACP updates, so a message can arrive as several text chunks.
`next_offset` loads subsequent events. Thought chunks are omitted. Data is
read through ACP; the bridge does not modify AGY's conversation databases.

## Existing Conversations and Terminals

Saved conversations are listed through `session/list` and loaded through
`session/load`, preserving their history. Use `agy_send_message` to continue an
existing conversation. A second prompt on an already running MCP-managed
conversation is rejected; wait for completion or cancel first.

This endpoint manages an ACP process, not an existing interactive AGY terminal.
It cannot inject keystrokes or promise shared execution with a terminal that
already owns a conversation. Finish or stop work in that terminal before
continuing the conversation through MCP. `not_managed` means this service does
not know the live execution state; it does not claim that another app is idle.

To move a conversation back to a terminal, finish the MCP task and use AGY's
normal `agy --conversation SESSION_ID` command. Avoid sending work to the same
conversation from independent controllers at the same time.

## Installation

Requires Python 3.12+, uv, an installed and signed-in `agy` CLI. Verified with
AGY ACP 1.5.21 and Codex CLI 0.172.0. In this directory:

```sh
uv sync --locked
```

The supplied LaunchAgent uses this Mac's absolute paths. Install and start it
with existing launchd commands:

```sh
ln -s "$PWD/com.sqfzy.agy-sessions-mcp.plist" \
  "$HOME/Library/LaunchAgents/com.sqfzy.agy-sessions-mcp.plist"
launchctl bootstrap "gui/$(id -u)" \
  "$HOME/Library/LaunchAgents/com.sqfzy.agy-sessions-mcp.plist"
codex mcp add agy-sessions --url http://127.0.0.1:4327/mcp
```

For a foreground run instead, use `uv run --locked agy-sessions-mcp`. Run only
one copy on port 4327. The service binds to localhost; keep the endpoint local.

Inspect and restart the installed service:

```sh
launchctl print "gui/$(id -u)/com.sqfzy.agy-sessions-mcp"
launchctl kickstart -k "gui/$(id -u)/com.sqfzy.agy-sessions-mcp"
tail -n 50 "$HOME/Library/Logs/agy-sessions-mcp.log"
```

Restarting the service interrupts active ACP requests. Conversation history
remains in AGY storage, but the bridge's live statuses and pending permissions
are in memory. After a restart, read or continue saved conversations by ID.
Do not automatically retry a message whose outcome is uncertain.

## Verification

```sh
uv run --locked pytest -q
uv run --locked ruff check .
uv run --locked ruff format --check .
```

Tests use a small ACP peer to check response routing, replayed history,
concurrent load, permission handling, cancellation, disconnects, and preservation
of sessions and tasks across separate stateless HTTP requests.

The opt-in live test creates an AGY verification conversation in `/tmp` and
sends two short model requests without tools or file modifications:

```sh
uv run --locked python tests/live_check.py
```
