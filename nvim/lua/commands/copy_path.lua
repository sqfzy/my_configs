local M = {}

function M.copy()
  local lines = vim.fn.getregion(vim.fn.getpos "v", vim.fn.getpos ".", {
    type = vim.fn.mode(),
    exclusive = vim.o.selection == "exclusive",
  })
  -- Continuation indentation belongs to the terminal layout. Spaces inside
  -- each selected line can be part of a directory name and must survive.
  for i = 2, #lines do
    lines[i] = lines[i]:gsub("^[ \t]+", "")
  end
  vim.fn.setreg("+", table.concat(lines), "v")
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "nx", false)
end

return M
