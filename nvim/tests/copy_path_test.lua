-- nvim --headless -u NONE -l ~/.config/nvim/tests/copy_path_test.lua
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":h:h")
vim.opt.runtimepath:prepend(root)
vim.g.mapleader = " "
local clipboard
vim.g.clipboard = {
  name = "test clipboard",
  copy = {
    ["+"] = function(lines, regtype) clipboard = { lines = lines, regtype = regtype } end,
    ["*"] = function() end,
  },
  paste = {
    ["+"] = function() return { clipboard.lines, clipboard.regtype } end,
    ["*"] = function() return { {}, "v" } end,
  },
}
local map = dofile(root .. "/lua/plugins/astrocore.lua").opts.mappings.x["<Leader>yp"]
vim.keymap.set("x", "<Leader>yp", map[1])

local function press(keys) vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, false, true), "xt", false) end

local function check(lines, first, last, expected, mode)
  vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
  vim.api.nvim_win_set_cursor(0, first)
  press(mode or "v")
  vim.api.nvim_win_set_cursor(0, last)
  press " yp"
  assert(clipboard and table.concat(clipboard.lines, "\n") == expected, vim.inspect(clipboard))
  assert(clipboard.regtype == "v", "Path must paste without an extra newline")
  assert(vim.fn.mode() == "n", "Copy should exit Visual mode")
  assert(vim.fn.getreg "0" == "original yank register", "Copy must preserve the yank register")
end

vim.fn.setreg('"', "original unnamed register")
vim.fn.setreg("0", "original yank register")
check(
  { "/Users/My Notes/long", "    directory/file name.md" },
  { 1, 0 },
  { 2, 25 },
  "/Users/My Notes/longdirectory/file name.md"
)
check(
  { "prefix /Users/My Notes/", "  中文目录/file name.md trailing" },
  { 1, 7 },
  { 2, #"  中文目录/file name.md" - 1 },
  "/Users/My Notes/中文目录/file name.md"
)
check(
  { "  /Users/My  Notes/file name.md  " },
  { 1, 0 },
  { 1, #"  /Users/My  Notes/file name.md  " - 1 },
  "  /Users/My  Notes/file name.md  "
)
vim.o.selection = "exclusive"
check({ "/tmp/my notes.md!" }, { 1, 0 }, { 1, 16 }, "/tmp/my notes.md")
vim.o.selection = "inclusive"
check({ "/tmp/a", "\tb/c" }, { 2, 3 }, { 1, 0 }, "/tmp/ab/c")
print "PASS visual shortcut, wrapped paths, spaces, Unicode, reverse/exclusive selection, and register preservation"
vim.cmd "qa!"
