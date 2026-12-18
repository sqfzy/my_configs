local source = debug.getinfo(1, "S").source:sub(2)
local configuration_directory = vim.fn.fnamemodify(source, ":p:h:h")
vim.opt.runtimepath:append(configuration_directory)
vim.opt.runtimepath:append(vim.fn.stdpath "data" .. "/lazy/sidekick.nvim")
vim.o.columns, vim.o.lines = 160, 50
vim.o.hidden = true

local core = dofile(configuration_directory .. "/lua/plugins/astrocore.lua")
for _, autocmds in pairs(core.opts.autocmds) do
  for _, autocmd in ipairs(autocmds) do
    if autocmd.event == "TermOpen" then vim.api.nvim_create_autocmd(autocmd.event, { callback = autocmd.callback }) end
  end
end

local temporary_directory = vim.fn.tempname()
vim.fn.mkdir(temporary_directory .. "/prompts", "p")
vim.env.CODEX_SQLITE_HOME = temporary_directory
local first_thread = "01a1b47a-9d93-7a11-b574-7af0709bae1b"
local second_thread = "01a1b47a-9d93-7a11-b574-7af0709bae1c"
local third_thread = "01a1b47a-9d93-7a11-b574-7af0709bae1d"
local sql = ([[
  CREATE TABLE threads(id, name, title, first_user_message, preview);
  INSERT INTO threads VALUES ('%s', '已保存的标题', 'fallback', 'first', 'preview');
  INSERT INTO threads VALUES ('%s', NULL, '', '第一条用户消息', 'preview');
]]):format(first_thread, second_thread)
local sqlite = vim.system({ "sqlite3", "-init", "/dev/null", temporary_directory .. "/state_5.sqlite", sql }):wait()
assert(sqlite.code == 0, sqlite.stderr)
local fixture = temporary_directory .. "/codex-fixture"
vim.fn.writefile({
  "#!/bin/sh",
  'test "$1" = "--no-alt-screen" || exit 2',
  "printf 'Codex terminal fixture\\n1\\n2\\n3\\n4\\n5\\n'",
  "while IFS= read -r line; do",
  [[  case "$line" in]],
  [[    'title '*) printf '\033]0;%s\007' "${line#title }" ;;]],
  [[    *) printf '%s\n' "$line" ;;]],
  "  esac",
  "done",
}, fixture)
vim.fn.setfperm(fixture, "rwx------")
vim.fn.writefile({ "fn main() {", '    println!("selected code");', "}" }, temporary_directory .. "/sample.rs")
vim.fn.writefile(
  { "Implement {库名}", "```rust", "fn example() {}", "```" },
  temporary_directory .. "/prompts/task.md"
)
local previous_directory = vim.fn.getcwd()
vim.cmd.cd(temporary_directory)
vim.cmd.edit(temporary_directory .. "/sample.rs")
local editor = vim.api.nvim_get_current_win()

require("sidekick").setup {
  nes = { enabled = false },
  copilot = { status = { enabled = false } },
  cli = { watch = false, mux = { enabled = false } },
}
local title_config = require("commands.codex_titles").title_config
require("sidekick.config").cli.tools = { codex = { cmd = { fixture, "--no-alt-screen", "-c", title_config } } }
local manager = require "commands.codex_sessions"
manager.setup()
local terminals, messages, warnings = {}, {}, {}
vim.notify = function(message, level) warnings[#warnings + 1] = { message = message, level = level } end
local clipboard = { lines = {}, regtype = "v" }
local clipboard_copies = 0
vim.g.clipboard = {
  name = "test clipboard",
  copy = {
    ["+"] = function(lines, regtype)
      clipboard = { lines = lines, regtype = regtype }
      clipboard_copies = clipboard_copies + 1
    end,
    ["*"] = function() end,
  },
  paste = {
    ["+"] = function() return { clipboard.lines, clipboard.regtype } end,
    ["*"] = function() return { {}, "v" } end,
  },
}

local function wait_for(predicate, message) assert(vim.wait(3000, predicate, 10), message) end

local function set_title(state, title)
  vim.api.nvim_chan_send(state.terminal.job, "title " .. title .. "\n")
  wait_for(function() return vim.b[state.terminal.buf].term_title == title end, "Terminal title must update via OSC")
end

local function track(state)
  assert(state and state.terminal:is_running(), "A new session must have a running process")
  local terminal = state.terminal
  terminals[#terminals + 1] = terminal
  messages[state.session.id] = {}
  -- Capture the transport boundary without submitting any requests to an AI service.
  terminal.send = function(_, text) table.insert(messages[state.session.id], text) end
  return state
end

local function check()
  local first = track(manager.new())
  local second = track(manager.new())
  assert(first.session.id ~= second.session.id, "Same-directory sessions must have different IDs")
  assert(first.terminal.buf ~= second.terminal.buf, "Sessions must have independent buffers")
  assert(
    vim.fn.jobpid(first.terminal.job) ~= vim.fn.jobpid(second.terminal.job),
    "Sessions must have independent processes"
  )
  assert(first.terminal:is_running() and not first.terminal:is_open(), "Creating another session only hides the first")
  assert(manager.current().session.id == second.session.id, "New session becomes active")
  assert(second.tool.cmd[2] == "--no-alt-screen", "Every slot preserves Codex flags")
  local first_job = first.terminal.job

  vim.api.nvim_set_current_win(editor)
  manager.send { msg = "{file}" }
  wait_for(function() return #messages[second.session.id] == 1 end, "File reference must reach the active session")
  assert(messages[second.session.id][1]:find("@sample.rs", 1, true), "Send includes the source file")
  assert(#messages[first.session.id] == 0, "Send must not reach the inactive session")
  vim.api.nvim_set_current_win(editor)
  vim.cmd "normal! ggVj"
  manager.send { msg = "{selection}" }
  wait_for(function() return #messages[second.session.id] == 2 end, "Selection must reach the active session")
  assert(messages[second.session.id][2]:find("selected code", 1, true), "Selection survives terminal focus changes")
  print "PASS independent same-directory processes/buffers and active file/selection routing"

  local labels
  vim.ui.select = function(items, opts, callback)
    labels = vim.tbl_map(opts.format_item, items)
    callback(nil)
  end
  manager.select()
  assert(
    labels[1]:find("新会话", 1, true) and labels[2]:find("新会话", 1, true),
    "Fresh sessions have no chat titles"
  )
  set_title(first, first_thread)
  set_title(second, second_thread)
  manager.select()
  assert(labels[1]:find("已保存的标题", 1, true), "A saved name takes precedence over its first message")
  assert(labels[2]:find("第一条用户消息", 1, true), "An unnamed chat gets its own first-message summary")
  set_title(second, "改名后的会话")
  manager.select()
  assert(labels[2]:find("改名后的会话", 1, true), "The picker refreshes titles emitted by Codex")
  set_title(second, third_thread)
  manager.select()
  assert(labels[2]:find("新会话", 1, true), "Starting another chat in the same terminal clears the previous title")
  print "PASS same-directory title isolation, first-message fallback, rename and chat reset"

  local choices
  vim.ui.select = function(items, opts, callback)
    choices = items
    assert(opts.format_item(items[2]):find("●", 1, true), "Picker marks the active session")
    callback(items[1])
  end
  manager.select()
  wait_for(function() return first.terminal:is_focused() end, "Picker must focus the chosen session")
  assert(#choices == 2 and not second.terminal:is_open(), "Picker shows live sessions and hides the previous terminal")
  manager.toggle()
  wait_for(function() return not first.terminal:is_open() end, "Toggle hides the active terminal")
  assert(first.terminal:is_running() and first.terminal.job == first_job, "Toggle preserves the same process")
  manager.toggle()
  wait_for(function() return first.terminal:is_focused() end, "Toggle reopens the active terminal")
  manager.focus()
  wait_for(function() return vim.api.nvim_get_current_win() == editor end, "Focus returns to the editor")
  manager.focus()
  wait_for(function() return first.terminal:is_focused() end, "Focus returns to the active terminal")

  second.terminal:show()
  vim.api.nvim_set_current_win(second.terminal.win)
  assert(manager.current().session.id == second.session.id, "Manually entering a terminal selects its session")
  print "PASS session picker, hide/reopen, focus and manual buffer activation"

  vim.cmd "stopinsert"
  vim.api.nvim_win_set_cursor(second.terminal.win, { 2, 0 })
  local cursor = vim.api.nvim_win_get_cursor(second.terminal.win)
  local view = vim.api.nvim_win_call(second.terminal.win, vim.fn.winsaveview)
  vim.api.nvim_set_current_win(editor)
  vim.api.nvim_chan_send(second.terminal.job, "background-output-marker\n")
  wait_for(function()
    local lines = vim.api.nvim_buf_get_lines(second.terminal.buf, 0, -1, false)
    return table.concat(lines, "\n"):find("background-output-marker", 1, true)
  end, "The unfocused Codex terminal must receive output")
  vim.wait(50)
  vim.api.nvim_set_current_win(second.terminal.win)
  local restored_cursor = vim.api.nvim_win_get_cursor(second.terminal.win)
  assert(
    vim.deep_equal(restored_cursor, cursor),
    ("Returning to an outputting Codex terminal must preserve cursor %s, got %s"):format(
      vim.inspect(cursor),
      vim.inspect(restored_cursor)
    )
  )
  local restored_view = vim.api.nvim_win_call(second.terminal.win, vim.fn.winsaveview)
  assert(restored_view.topline == view.topline, "Returning to Codex preserves the scroll position")
  print "PASS cursor and scroll preservation when returning to an outputting Codex terminal"

  local prompt_callback, prompt_items
  package.loaded.snacks = {
    picker = {
      select = function(items, _, callback)
        prompt_items = {}
        for _, item in ipairs(items) do
          prompt_items[item.text] = item
        end
        prompt_callback = callback
      end,
    },
  }
  first.terminal:hide()
  second.terminal:hide()
  vim.api.nvim_set_current_win(editor)
  local window_count = #vim.api.nvim_list_wins()
  require("commands.codex_prompts").select(temporary_directory .. "/prompts")
  local prompt_item = prompt_items["Work / task"]
  assert(prompt_item and prompt_callback, "Work prompt files remain available")
  prompt_callback(prompt_item)
  local prompt_body = table.concat(vim.fn.readfile(temporary_directory .. "/prompts/task.md", "b"), "\n")
  assert(table.concat(clipboard.lines, "\n") == prompt_body, "Copy preserves placeholders, code blocks and newlines")
  assert(clipboard.regtype == "v", "Prompt uses a characterwise clipboard register")
  assert(vim.api.nvim_get_current_win() == editor, "Copy keeps editor focus")
  assert(#vim.api.nvim_list_wins() == window_count, "Copy preserves the window layout")
  assert(not first.terminal:is_open() and not second.terminal:is_open(), "Copy keeps Codex terminals hidden")
  assert(#messages[first.session.id] == 0 and #messages[second.session.id] == 2, "Copy leaves session input intact")

  local builtin = prompt_items["内置 / file"]
  assert(builtin and builtin.preview.text:find("@sample.rs", 1, true), "Built-in prompts retain editor context")
  prompt_callback(builtin)
  assert(table.concat(clipboard.lines, "\n") == builtin.preview.text, "Copy matches the rendered built-in preview")
  local previous_clipboard = clipboard
  local previous_copies = clipboard_copies
  prompt_callback(nil)
  assert(clipboard == previous_clipboard and clipboard_copies == previous_copies, "Cancel preserves the clipboard")

  require("commands.codex_prompts").select(temporary_directory .. "/prompts")
  second.terminal:close()
  prompt_callback(prompt_item)
  assert(table.concat(clipboard.lines, "\n") == prompt_body, "Copy succeeds after the active session ends")
  assert(#messages[first.session.id] == 0, "Copy leaves surviving session input intact")
  assert(manager.current().session.id == first.session.id, "A surviving session replaces a dead active session")
  local third = track(manager.new())
  assert(third.tool.name == "codex_3", "New sessions cannot collide with a closed slot")
  vim.ui.select = function(items, _, callback)
    choices = items
    callback(nil)
  end
  manager.select()
  assert(
    #choices == 2 and choices[1].tool.name == "codex_1" and choices[2].tool.name == "codex_3",
    "Closed sessions are not listed"
  )
  print "PASS literal/built-in prompt copying, cancellation, closed-session independence and new-slot allocation"

  first.terminal:close()
  third.terminal:close()
  vim.api.nvim_set_current_win(editor)
  require("commands.codex_prompts").select(temporary_directory .. "/prompts")
  prompt_callback(prompt_items["Work / task"])
  assert(table.concat(clipboard.lines, "\n") == prompt_body, "Copy works without a Codex session")
  assert(manager.current() == nil, "Copy keeps the session list empty")
  assert(vim.api.nvim_get_current_win() == editor, "Copy without a session keeps editor focus")
  print "PASS clipboard-only prompt selection without a running session"

  vim.cmd "normal! ggVj"
  manager.send { msg = "{selection}", submit = true }
  local fourth = track(manager.current())
  wait_for(function() return #messages[fourth.session.id] == 1 end, "Sending without a session creates one")
  assert(
    messages[fourth.session.id][1]:find("selected code", 1, true),
    "Initial send captures selection before starting a terminal"
  )
  assert(#messages[fourth.session.id] == 1, "Content is drafted without automatically submitting it")
  fourth.terminal:close()
  vim.api.nvim_set_current_win(editor)
  manager.toggle()
  track(manager.current())
  print "PASS first-send selection capture and automatic session creation"
end

local ok, error_message = xpcall(check, debug.traceback)
for _, terminal in ipairs(terminals) do
  terminal:close()
end
require("sidekick.cli.watch").disable()
vim.cmd.cd(previous_directory)
vim.fn.delete(temporary_directory, "rf")
if not ok then error(error_message) end
