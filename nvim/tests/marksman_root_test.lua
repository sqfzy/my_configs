local source = debug.getinfo(1, "S").source:sub(2)
vim.opt.runtimepath:append(vim.fn.fnamemodify(source, ":p:h:h"))
vim.opt.runtimepath:append(vim.fn.stdpath "data" .. "/lazy/nvim-lspconfig")

for _, plugin in ipairs(require "plugins.markdown") do
  if plugin[1] == "AstroNvim/astrolsp" then vim.lsp.config("marksman", plugin.opts.config.marksman) end
end

local base = vim.fn.tempname()
local original_home = vim.env.HOME
vim.lsp.log.get_filename()
vim.fn.mkdir(base .. "/work_space/.git", "p")
vim.fn.mkdir(base .. "/work_space/project/.git", "p")
vim.fn.mkdir(base .. "/work_space/worktree", "p")
vim.fn.writefile({ "gitdir: /unused" }, base .. "/work_space/worktree/.git")
vim.fn.mkdir(base .. "/notes", "p")
vim.fn.writefile({}, base .. "/notes/.marksman.toml")
base = assert(vim.uv.fs_realpath(base))
vim.env.HOME = base

local starts = {}
vim.lsp.start = function(config) starts[#starts + 1] = config end
vim.lsp.config("marksman", { cmd = { "/usr/bin/true" } })
vim.lsp.enable "marksman"

local function open_markdown(directory)
  starts = {}
  local buffer = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(buffer)
  vim.api.nvim_buf_set_name(buffer, directory .. "/README.md")
  vim.bo[buffer].filetype = "markdown"
  vim.wait(200, function() return #starts > 0 end, 5)
end

local ok, err = xpcall(function()
  open_markdown(base .. "/work_space")
  assert(#starts == 0, "Marksman must not scan the workspace container as one Git project")
  for _, directory in ipairs { "/work_space/project", "/work_space/worktree", "/notes" } do
    open_markdown(base .. directory)
    assert(#starts == 1, "Marksman still starts for " .. directory)
    assert(starts[1].root_dir == base .. directory, "Marksman selects the individual project root")
  end
end, debug.traceback)

vim.lsp.enable("marksman", false)
vim.env.HOME = original_home
vim.fn.delete(base, "rf")
assert(ok, err)
print "PASS Marksman excludes work_space and preserves Git repositories, worktrees, and note projects"
