-- Run with the normal configuration:
-- nvim --headless -i NONE -n '+luafile ~/.config/nvim/tests/rust_analyzer_clients_test.lua'
local base = vim.fn.tempname()
vim.fn.mkdir(base, "p")
base = assert(vim.uv.fs_realpath(base))

local function open_project(name)
  local root = base .. "/" .. name
  vim.fn.mkdir(root .. "/src", "p")
  vim.fn.writefile({
    "[package]",
    'name = "' .. name .. '"',
    'version = "0.1.0"',
    'edition = "2021"',
    "[profile.rust-analyzer]",
    'inherits = "dev"',
  }, root .. "/Cargo.toml")
  local file = root .. "/src/lib.rs"
  vim.fn.writefile({ "pub struct Value;", "pub fn example() -> Value { Value }" }, file)
  vim.cmd.edit { args = { file } }
  return vim.api.nvim_get_current_buf(), root
end

local function clients(bufnr) return vim.lsp.get_clients { name = "rust-analyzer", bufnr = bufnr } end

local function wait_for_client(bufnr, root)
  local attached
  assert(
    vim.wait(15000, function()
      for _, client in ipairs(clients(bufnr)) do
        if client.root_dir == root then
          attached = client
          return true
        end
      end
    end, 25),
    "rust-analyzer did not attach for " .. root
  )
  return attached
end

local function check()
  local first, first_root = open_project "first"
  local first_client = wait_for_client(first, first_root)

  local second, second_root = open_project "second"
  assert(vim.wait(10000, function() return #clients(second) > 0 end, 25), "Second project did not attach")
  -- Seed the second client explicitly to reproduce the overlapping workspaces
  -- independently of how quickly Cargo and both LSP clients initialize.
  local config = vim.tbl_extend("force", first_client.config, {
    root_dir = second_root,
    workspace_folders = { { name = second_root, uri = vim.uri_from_fname(second_root) } },
  })
  vim.lsp.start(config, {
    bufnr = second,
    reuse_client = function(client) return client.name == config.name and client.root_dir == second_root end,
  })
  local second_client = wait_for_client(second, second_root)

  vim.cmd.buffer(first)
  vim.cmd.RustAnalyzer "start"
  assert(
    vim.wait(10000, function()
      return vim.iter(second_client.workspace_folders):any(function(folder) return folder.name == first_root end)
    end, 25),
    "The second client did not try to adopt the first workspace"
  )
  local attach_finished = false
  vim.schedule(function() attach_finished = true end)
  assert(vim.wait(1000, function() return attach_finished end, 10), "LspAttach cleanup did not finish")
  for _, project in ipairs { { first, first_root }, { second, second_root } } do
    local attached = clients(project[1])
    assert(#attached == 1, ("Expected one client for %s, got %d"):format(project[2], #attached))
    assert(attached[1].root_dir == project[2], "Kept the client from the wrong Cargo project")
  end
  print "PASS one rust-analyzer client per buffer after opening and reattaching two Cargo projects"
end

local ok, err = xpcall(check, debug.traceback)
vim.fn.delete(base, "rf")
if not ok then io.stderr:write(err .. "\n") end
vim.cmd(ok and "qa!" or "cquit 1")
