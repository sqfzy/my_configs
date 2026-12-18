-- This will run last in the setup process.

if vim.fn.has "wsl" == 1 then
  vim.g.clipboard = {
    name = "win32yank",
    copy = {
      ["+"] = "win32yank.exe -i --crlf",
      ["*"] = "win32yank.exe -i --crlf",
    },
    paste = {
      ["+"] = "win32yank.exe -o --lf",
      ["*"] = "win32yank.exe -o --lf",
    },
    cache_enabled = 0,
  }
elseif vim.env.NVIM_MINIMAL then
  vim.g.clipboard = {
    name = "OSC 52",
    copy = {
      ["+"] = require("vim.ui.clipboard.osc52").copy "+",
      ["*"] = require("vim.ui.clipboard.osc52").copy "*",
    },
    paste = {
      ["+"] = require("vim.ui.clipboard.osc52").paste "+",
      ["*"] = require("vim.ui.clipboard.osc52").paste "*",
    },
  }
end

local ok, devicons = pcall(require, "nvim-web-devicons")
if ok then
  devicons.set_icon {
    typ = {
      icon = "󰰤",
      color = "#239dad",
      cterm_color = "31",
      name = "Typst",
    },
    mmd = {
      icon = "Y",
      color = "#fd366e",
      name = "Mmd",
    },
  }
end
