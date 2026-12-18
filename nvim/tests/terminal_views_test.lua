-- nvim --headless -u NONE -l ~/.config/nvim/tests/terminal_views_test.lua
local source = debug.getinfo(1, "S").source:sub(2)
local configuration_directory = vim.fn.fnamemodify(source, ":p:h:h")
local child = vim.fn.jobstart({ vim.v.progpath, "--embed", "--headless", "-u", "NONE", "-i", "NONE", "-n" }, {
  rpc = true,
})
assert(child > 0, "The terminal test must start an embedded Neovim")

local function execute(code, ...) return vim.rpcrequest(child, "nvim_exec_lua", code, { ... }) end

local function wait_for(condition, message)
  assert(vim.wait(3000, function() return execute(condition) end, 10), message)
end

local function input(keys) vim.rpcrequest(child, "nvim_input", keys) end

local function reader_view()
  return execute [[
    return vim.api.nvim_win_call(terminal_views_test.reader, vim.fn.winsaveview)
  ]]
end

local function assert_reader_view(expected, step)
  local actual = reader_view()
  assert(
    vim.deep_equal(actual, expected),
    ("%s must preserve the history view, expected %s, got %s"):format(step, vim.inspect(expected), vim.inspect(actual))
  )
end

local function check()
  -- Terminal input mode needs an attached UI and a running input loop.
  vim.rpcrequest(child, "nvim_ui_attach", 160, 50, { rgb = true })
  execute(
    [[
      local root = ...
      local core = dofile(root .. "/lua/plugins/astrocore.lua")
      local terminal_events = { TermOpen = true, TermEnter = true, TermLeave = true, WinEnter = true, WinLeave = true }
      for _, autocmds in pairs(core.opts.autocmds) do
        for _, autocmd in ipairs(autocmds) do
          if terminal_events[autocmd.event] then
            vim.api.nvim_create_autocmd(autocmd.event, { callback = autocmd.callback })
          end
        end
      end
      terminal_views_test = { input = vim.api.nvim_get_current_win(), buf = vim.api.nvim_get_current_buf() }
      terminal_views_test.job = vim.fn.jobstart({ "cat" }, { term = true })
      vim.cmd("startinsert")
    ]],
    configuration_directory
  )
  wait_for("return vim.fn.mode() == 't'", "The terminal must enter input mode")
  execute [[vim.api.nvim_chan_send(terminal_views_test.job, string.rep("history output\n", 40))]]
  wait_for(
    "return vim.api.nvim_buf_line_count(terminal_views_test.buf) > 70",
    "The terminal must have enough history to scroll"
  )
  input "<C-\\><C-n>"
  wait_for("return vim.fn.mode() == 'n'", "The terminal must enter Normal mode")
  execute [[
    vim.cmd("vsplit")
    terminal_views_test.reader = vim.api.nvim_get_current_win()
    assert(vim.api.nvim_win_get_buf(terminal_views_test.reader) == terminal_views_test.buf)
    vim.api.nvim_win_set_cursor(terminal_views_test.reader, { 10, 4 })
    vim.cmd("normal! zt")
    vim.api.nvim_set_current_win(terminal_views_test.input)
    vim.api.nvim_win_set_cursor(terminal_views_test.input, { 20, 4 })
  ]]
  local saved_view = reader_view()
  input "a"
  wait_for("return vim.fn.mode() == 't'", "a must enter input mode in the input window")
  assert_reader_view(saved_view, "Entering input mode")

  input "typed prompt marker"
  wait_for(
    [[
      local lines = vim.api.nvim_buf_get_lines(terminal_views_test.buf, 0, -1, false)
      return table.concat(lines, "\n"):find("typed prompt marker", 1, true) ~= nil
    ]],
    "Typing must reach the terminal"
  )
  assert_reader_view(saved_view, "Typing a prompt in the other window")

  execute [[
    terminal_views_test.lines = vim.api.nvim_buf_line_count(terminal_views_test.buf)
    vim.api.nvim_chan_send(terminal_views_test.job, "\ncontinued output marker\n")
  ]]
  wait_for(
    "return vim.api.nvim_buf_line_count(terminal_views_test.buf) > terminal_views_test.lines",
    "The terminal must continue receiving output"
  )
  assert_reader_view(saved_view, "Receiving terminal output")
  execute [[
    assert(vim.api.nvim_win_get_cursor(terminal_views_test.input)[1] == vim.api.nvim_buf_line_count(terminal_views_test.buf),
      "The input window must follow the terminal cursor")
  ]]

  execute [[vim.api.nvim_set_current_win(terminal_views_test.reader)]]
  assert_reader_view(saved_view, "Switching directly from input mode to the history window")
  wait_for("return vim.fn.mode() == 'n'", "The history window must restore Normal mode")
  input "5j"
  wait_for(
    "return vim.api.nvim_win_get_cursor(terminal_views_test.reader)[1] == 15",
    "The history view must navigate normally"
  )
  saved_view = reader_view()
  execute [[vim.api.nvim_set_current_win(terminal_views_test.input)]]
  wait_for("return vim.fn.mode() == 't'", "The input window must restore its own input mode")
  assert_reader_view(saved_view, "Returning to the input window")
  input "another prompt marker"
  wait_for(
    [[
      local lines = vim.api.nvim_buf_get_lines(terminal_views_test.buf, 0, -1, false)
      return table.concat(lines, "\n"):find("another prompt marker", 1, true) ~= nil
    ]],
    "Restored input mode must accept typing"
  )
  execute [[vim.api.nvim_set_current_win(terminal_views_test.reader)]]
  assert_reader_view(saved_view, "Returning to the independently navigated history view")
  wait_for("return vim.fn.mode() == 'n'", "The history window must keep its own Normal mode")

  execute [[vim.api.nvim_set_current_win(terminal_views_test.input)]]
  wait_for("return vim.fn.mode() == 't'", "The input window must resume input before mouse switching")
  local position =
    execute([[return vim.fn.screenpos(terminal_views_test.reader, ...)]], saved_view.lnum, saved_view.col + 1)
  vim.rpcrequest(child, "nvim_input_mouse", "left", "press", "", 0, position.row - 1, position.col - 1)
  vim.rpcrequest(child, "nvim_input_mouse", "left", "release", "", 0, position.row - 1, position.col - 1)
  wait_for("return vim.fn.mode() == 'n'", "Mouse switching must restore history Normal mode")
  assert_reader_view(saved_view, "Mouse switching from input to history")
  execute [[vim.api.nvim_set_current_win(terminal_views_test.input)]]
  wait_for("return vim.fn.mode() == 't'", "Mouse switching must preserve the other window's input mode")
  print "PASS independent terminal views and modes during input, output, navigation, direct switching and mouse switching"
end

local ok, error_message = xpcall(check, debug.traceback)
pcall(vim.rpcrequest, child, "nvim_command", "qa!")
vim.fn.jobwait({ child }, 3000)
if not ok then error(error_message) end
