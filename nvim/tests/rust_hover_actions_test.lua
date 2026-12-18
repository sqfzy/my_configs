-- Run with the normal configuration:
-- nvim --headless -i NONE -n '+luafile ~/.config/nvim/tests/rust_hover_actions_test.lua'
local root = vim.fn.tempname()
vim.fn.mkdir(root .. "/src", "p")
vim.fn.writefile({
  "[package]",
  'name = "rust_hover_probe"',
  'version = "0.1.0"',
  'edition = "2021"',
  "[profile.rust-analyzer]",
  'inherits = "dev"',
}, root .. "/Cargo.toml")
local file = root .. "/src/main.rs"
vim.fn.writefile({
  "struct Producer { value: u64 }",
  "fn main() {",
  "    let performance = Producer { value: 1 };",
  "    let _ = performance.value;",
  "}",
}, file)
local client

local function check()
  require("lazy").load { plugins = { "rustaceanvim" } }
  local config = require("rustaceanvim.config.internal").server
  -- Register Rust's hover command handlers without starting a second client.
  config.auto_attach = false
  vim.api.nvim_buf_set_name(0, file)
  vim.api.nvim_buf_set_lines(0, 0, -1, false, vim.fn.readfile(file))
  vim.bo.modified = false
  vim.cmd "setfiletype rust"
  local buffer = vim.api.nvim_get_current_buf()
  local settings = config.settings(root, config.default_settings)
  local id = assert(vim.lsp.start {
    name = "rust_hover_probe",
    cmd = { vim.fn.stdpath "data" .. "/mason/bin/rust-analyzer" },
    root_dir = root,
    capabilities = vim.deepcopy(config.capabilities),
    settings = settings,
    init_options = settings["rust-analyzer"],
  })
  client = assert(vim.lsp.get_client_by_id(id))
  assert(vim.wait(15000, function() return client.initialized end, 50), "rust-analyzer initialization timed out")
  local hover
  assert(
    vim.wait(20000, function()
      local response = client:request_sync("textDocument/hover", {
        textDocument = { uri = vim.uri_from_fname(file) },
        position = { line = 2, character = 10 },
      }, 1000, buffer)
      hover = response and response.result
      return hover and hover.contents and not vim.tbl_isempty(hover.contents)
    end, 100),
    "No hover information returned for the variable"
  )
  local action_index
  for index, action in ipairs(hover.actions and hover.actions[1].commands or {}) do
    if action.command == "rust-analyzer.gotoLocation" and action.title == "Producer" then action_index = index end
  end
  assert(action_index, "Variable hover must include Go to Producer")
  require("rustaceanvim.hover_actions").handler(nil, hover, { bufnr = buffer, client_id = id })
  local float
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_get_config(win).relative ~= "" then
      local contents = table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false), "\n")
      if contents:find("Go to Producer", 1, true) then float = win end
    end
  end
  assert(float, "Hover actions must open a floating window")
  local lines = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(float), 0, -1, false)
  assert(
    lines[action_index]:find("Go to Producer", 1, true),
    "Hover must display the type navigation action: " .. vim.inspect(lines)
  )
  vim.api.nvim_set_current_win(float)
  vim.api.nvim_win_set_cursor(float, { action_index, 0 })
  local enter = vim.fn.maparg("<CR>", "n", false, true)
  assert(type(enter.callback) == "function", "Hover actions must be executable with Enter")
  enter.callback()
  assert(vim.api.nvim_get_current_buf() == buffer, "Hover action must navigate to the type's source file")
  assert(vim.api.nvim_win_get_cursor(0)[1] == 1, "Hover action must jump to the struct definition")
  print "PASS actual rust-analyzer hover, rendered Go to Type action, and Enter navigation"
end

local ok, error_message = xpcall(check, debug.traceback)
if client then client:stop(true) end
vim.wait(100, function() return client == nil or client:is_stopped() end, 10)
vim.fn.delete(root, "rf")
if not ok then
  io.stderr:write(error_message .. "\n")
  vim.cmd "cquit 1"
else
  vim.cmd "qa!"
end
