# Codex Sessions MCP

Let Antigravity (AGY), a terminal, and Neovim work in the same Codex sessions.
The Rust MCP server connects to the standard Codex app-server daemon over its
local Unix socket. Codex owns conversation storage, authentication, and execution.

## Use From AGY

The global AGY MCP configuration registers `codex-sessions`. Start a new AGY
conversation after registration, then ask it, for example:

> Create a Codex session in /Users/sqfzy/work_space/my_configs, ask it to inspect
> the repository without editing files, and report the result when it finishes.

| Tool | Purpose | Main arguments |
| --- | --- | --- |
| `codex_list_sessions` | List saved main sessions across providers | `cwd`, `search`, `provider`, `limit`, `cursor`, `archived` |
| `codex_read_session` | Read metadata and full turn items, newest first | `thread_id`, `limit`, `cursor` |
| `codex_create_session` | Create an empty session | `cwd` (absolute), optional `name`, `model` |
| `codex_send_message` | Send a task or steer running work | `thread_id`, `message`, optional `model`, `effort` |
| `codex_get_status` | Read runtime status, latest turn, output and errors | `thread_id` |

AGY-created sessions use the server's configured provider and model. Resuming
an existing session preserves its provider and model unless a model override is
supplied. The bridge does not force a LiteLLM provider or reject personal accounts.
Creation does not start generation; use its returned ID to send the first
message. Codex may omit an empty session from saved-history lists until it has
received that message.

Sending returns immediately. Poll status and check `latest_turn.status`:
`completed` means success; `failed` and `interrupted` do not. A newly created
session has a null `latest_turn`. `status.activeFlags` and
`interactive_requests` can indicate a need for human input; open the shared
terminal to respond. The MCP does not automatically answer interactive requests
or change the configured approval and sandbox policies.

`codex_read_session` returns `history.nextCursor` for older turns. Pass it as
`cursor` on the next read. Session listing has its own top-level `nextCursor`.
Historical items can contain command output and file changes as well as messages.

## Share With a Terminal or Neovim

```fish
# Create an interactive session on the same daemon used by MCP.
codex-shared

# Join a session created by AGY.
codex-shared THREAD_ID
```

`codex-shared` calls `codex-sessions-mcp terminal`, which launches ordinary
`codex --remote` against the shared daemon. Standalone `codex` keeps its normal
startup behavior.

The launcher passes the caller's current directory as `--cd` for remote
fork/resume. An explicit `-C` or `--cd` takes precedence, so the existing
`tui.resume_cwd = "current"` preference works with the shared server.

Creation and status results also include a `terminal_command` that uses
`codex --remote ... resume THREAD_ID` directly. Both clients receive the same
conversation events, so an AGY task appears in the terminal and terminal input
appears in MCP history. Sending to a running turn adds steering input to that
turn rather than starting a second executor.

Neovim's existing `Space+an` uses the shared terminal launcher. Its session
switcher, show/hide, focus and context-sending shortcuts keep their existing
behavior. An already running Neovim needs a restart to pick up the launcher.
To join an AGY session explicitly in a Neovim terminal, run:

```vim
:terminal codex-shared THREAD_ID
```

Sessions running in an independent Codex process do not become shared merely
because they use the same state directory. Finish or stop that process before
resuming its ID through `codex-shared`. A `notLoaded` status only describes the
shared server, not every Codex process on the machine.

If a terminal displays **This conversation is open in another app**, its
executor is competing with the app-server that already owns the conversation.
This can happen in a Neovim instance that was started before the shared launcher
was configured: changing the Lua file does not replace an existing terminal
process. Leave the locked terminal view and join the same conversation with
`codex-shared THREAD_ID`, or open a new Neovim terminal explicitly:

```vim
:terminal codex-sessions-mcp terminal THREAD_ID
```

Retrying in the old executor does not change its server connection. Keep the
shared daemon running; it may still be executing the task assigned by AGY.

## Installation and Configuration

The MCP executable is installed at `~/.local/bin/codex-sessions-mcp`.
Register it and start the standard daemon with existing commands:

```sh
codex app-server daemon start
agy mcp add codex-sessions "$HOME/.local/bin/codex-sessions-mcp"
```

The bridge uses `~/.codex/app-server-control/app-server-control.sock` (or the
same relative path under `CODEX_HOME`). If this socket is unavailable, it runs
`codex app-server daemon start` and waits for the socket. An explicit `--socket`
connects to an already managed server without starting one.

Authentication and provider settings come from ordinary Codex configuration.
No LiteLLM key or separate LaunchAgent is required. The former
`com.sqfzy.codex-lite` LaunchAgent can be unloaded after its active work finishes.
Inspect the standard daemon with `codex app-server daemon version`; restart it
with `codex app-server daemon restart` after finishing active work.

Reconnect AGY and terminal clients after restarting the service or changing its
socket. Already running clients keep their old connections. The bridge reports
disconnected requests as errors and does not replay messages with uncertain
outcomes. Finish or stop a session's old executor before resuming the same ID
on the shared daemon.

## Verification

```sh
cargo test --locked
cargo clippy --locked --all-targets -- -D warnings
```

The protocol tests check interleaved notifications, out-of-order replies,
disconnects, preserving Codex provider selection, and a real observed race
where persisted partial history looks interrupted while the turn is still running.

The opt-in integration test creates a verification session in `/tmp`, sends two
short model requests through separate connections, and verifies listing,
history, state and shared context. It requires the configured provider:

```sh
cargo test --locked --test live -- --ignored --nocapture
```

Protocol reference: [Codex App Server](https://developers.openai.com/codex/app-server).
