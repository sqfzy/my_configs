local function run_on_jt_linux()
  vim.cmd "wall"
  local project_dir = vim.fs.root(0, ".vscode") or vim.fn.getcwd()
  vim.cmd.lcd(vim.fn.fnameescape(project_dir))
  require("overseer").run_task({ name = "Run on jt-linux" }, function(_, err)
    if err then vim.notify(err, vim.log.levels.ERROR) end
  end)
end

---@type LazySpec
return {
  "stevearc/overseer.nvim",
  cmd = { "OverseerRun", "OverseerToggle", "OverseerTaskAction" },
  opts = {},
  keys = {
    { "<Leader>Or", run_on_jt_linux, desc = "Save and run on jt-linux" },
    { "<Leader>Oo", "<Cmd>OverseerToggle<CR>", desc = "Task output" },
    { "<Leader>Ot", "<Cmd>OverseerRun<CR>", desc = "Select task" },
  },
}
