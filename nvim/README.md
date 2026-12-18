# Neovim Configuration

**NOTE:** Based on [AstroNvim](https://github.com/AstroNvim/AstroNvim) v7+ (requires Neovim 0.12+, optimized for 0.13).

## Local configuration layout

```text
nvim/
├── init.lua                 # Neovim entry point
├── lua/
│   ├── lazy_setup.lua       # AstroNvim and Lazy initialization
│   ├── community.lua        # Language and feature packs
│   ├── plugins/             # User plugin configuration overrides
│   │   └── rust.lua         # Rust LSP, rustaceanvim, keymaps, and autocmds
│   └── commands/            # User commands
├── after/ftplugin/          # Filetype-specific overrides
├── snippets/luasnippets/    # LuaSnip definitions
└── tests/                  # Headless regression tests
```

## Rust navigation

With the cursor on a variable, `gy` goes to its type definition and `gd` goes to
the variable's definition. `<A-k>` opens rustaceanvim's hover actions. Press
`gL` to enter the hover window, select a `Go to ...` action, and press Enter.
`<C-o>` returns to the previous location after a jump.

Overseer tasks use `<Space>O` in all filetypes: `<Space>Or` saves and runs on
jt-linux, `<Space>Oo` toggles task output, and `<Space>Ot` selects a task.

The Rust configuration preserves the `rust-analyzer.gotoLocation` client
capability when AstroLSP's command list is merged into rustaceanvim. Without
it, rust-analyzer omits type-navigation actions from hover responses.

Verify the real hover response and navigation with:

```shell
nvim --headless -i NONE -n '+luafile ~/.config/nvim/tests/rust_hover_actions_test.lua'
```

## Markdown editing

Prettier is installed through Mason and used by the existing none-ls formatter.
Press `<Space>W` to format and save; `<Space>w` only saves.

On macOS, install the clipboard image dependency with `brew install pngpaste`.
Save the Markdown file to give it a directory, then press `<Space>mi` or run
`:PasteImage` to paste an image. Enter a filename, or press Enter to use a
timestamp. Images are saved in `assets/` beside the Markdown file and inserted
using relative links such as `![](assets/2026-11-04-16-30-00.png)`. Pasted image
files are also copied into that directory. Run `:checkhealth img-clip` to check
the clipboard dependency.

## Codex in Neovim

Sidekick runs a shared Codex terminal through `codex-sessions-mcp terminal`, preserving
terminal scrollback for Normal-mode `j`/`k` and `J`/`K` navigation. Only Codex is
configured; Copilot Next Edit Suggestions and Copilot status tracking are
disabled. The terminal uses the same app-server as AGY's Codex MCP tools and
creates LiteLLM sessions. See [Codex Sessions MCP](../codex/sessions-mcp/README.md)
for setup, terminal attachment, provider configuration, and verification.

| Shortcut | Action |
| --- | --- |
| `<Space>an` | Start a new independent Codex session |
| `<Space>aa` | List and switch running Codex sessions |
| `<Space>ac` | Open or hide the active Codex session |
| `<Space>af` | Switch focus between the active Codex session and the editor |
| `<Space>ab` | Add the current file reference to the active Codex prompt |
| Visual `<Space>as` | Add the selected code to the active Codex prompt |
| `<Space>ap` | Preview and copy a Work or built-in prompt to the system clipboard |

Sessions have slot IDs `codex_1`, `codex_2`, and so on, each with its own process,
buffer, conversation, and `--no-alt-screen` flag. Switching sessions hides the
previous terminal without stopping it. The session picker refreshes the Codex
chat title each time it opens, including after `/rename`. For unnamed chats,
it reads the first-message summary by chat ID from Codex's local database
using `sqlite3` in read-only mode. A chat without a title or summary appears
as `新会话`. The list also shows the slot ID and working directory and marks
the active session. Entering an existing Codex terminal
also makes it active. If none is running, toggle, focus, or send starts one.

Run `nvim --headless -u NONE -l ~/.config/nvim/tests/codex_sessions_test.lua`
to check session isolation and routing with local terminal fixtures; no Codex
requests or credentials are used.

To read history while entering a prompt, leave terminal input mode with
`<C-\><C-n>` and run `:vsplit`. Both windows show the same terminal buffer.
Keep one window in Normal mode to navigate history, and press `a` or `i` in
the other window to enter prompts. Each window keeps its own cursor and scroll
position while the terminal receives output. Input and Normal modes are stored
per window. Switching directly to the history window restores its Normal mode
and saved view, and returning to the input window restores input mode.

Run `nvim --headless -u NONE -l ~/.config/nvim/tests/terminal_views_test.lua`
to verify independent input and history views with an embedded UI and a local
terminal process.

The prompt picker reads `.md` and `.txt` files recursively from
`/Users/sqfzy/work_space/my_notes/Work/prompt` each time it opens. Each non-empty
file becomes one `Work / filename` entry; subdirectory names are retained.
Built-in prompts appear under `内置 /`. Add or edit files in that directory to
update the list without restarting Neovim. Selecting a prompt copies the preview
text to the system clipboard. File contents are copied literally, including
placeholders such as `{库名}` and code blocks. Built-in prompts include the
captured editor context. Paste the copied prompt into your chosen application
and replace any placeholders before submitting.

Review the composed prompt in Codex and press Enter to submit it. Use `<C-q>`
inside its terminal to return to Normal mode, where the shortcuts above work.
To copy a wrapped path, enter Visual mode with `v`, select the path, and press
`<Space>yp`. This joins the selected lines and removes leading spaces or tabs
from continuation lines. Spaces inside each line and on the first selected line
are preserved. Use this shortcut for paths; ordinary `y` keeps normal text formatting.
Hiding the terminal preserves the running session. Multiplexer integration is
disabled, so closing Neovim ends its terminal; use `codex resume` to return to a
saved Codex chat later.

The current upstream `:checkhealth sidekick` also checks for Copilot and a
multiplexer even when those features are disabled. Missing Copilot/tmux messages
do not prevent this Codex-only terminal setup from working.

## 🛠️ Installation

#### Make a backup of your current nvim and shared folder

```shell
mv ~/.config/nvim ~/.config/nvim.bak
mv ~/.local/share/nvim ~/.local/share/nvim.bak
mv ~/.local/state/nvim ~/.local/state/nvim.bak
mv ~/.cache/nvim ~/.cache/nvim.bak
```

#### Create a new user repository from this template

Press the "Use this template" button above to create a new repository to store your user configuration.

You can also just clone this repository directly if you do not want to track your user configuration in GitHub.

#### Clone the repository

```shell
git clone https://github.com/<your_user>/<your_repository> ~/.config/nvim
```

#### Start Neovim

```shell
nvim
```
