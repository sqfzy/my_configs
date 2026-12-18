-- AstroLSP allows you to customize the features in AstroNvim's LSP configuration engine
-- Configuration documentation can be found with `:h astrolsp`

local Snacks = require "snacks"

---@type LazySpec
return {
  {
    "AstroNvim/astrolsp",
    ---@type AstroLSPOpts
    opts = {
      features = {
        codelens = true,
        inlay_hints = true,
        semantic_tokens = true,
        signature_help = false,
      },
      formatting = {
        format_on_save = {
          enabled = false,
        },
        timeout_ms = 1000,
      },
      servers = {
        "nushell",
      },
      ---@diagnostic disable: missing-fields
      config = {
        neocmake = {
          cmd = { "neocmakelsp", "stdio" },
        },
        tinymist = {
          single_file_support = true,
        },
        fish_lsp = {
          command = "fish-lsp",
          filetypes = { "fish" },
          args = { "start" },
        },
        clangd = {
          cmd = {
            "clangd",
            "--background-index",
            "--clang-tidy",
            "--header-insertion=iwyu",
            "--completion-style=detailed",
          },
          init_options = {
            fallbackFlags = { "--std=c++23" },
            usePlaceholders = true,
            completeUnimported = true,
            clangdFileStatus = true,
          },
        },
      },
      autocmds = {
        lsp_codelens_refresh = {
          cond = "textDocument/codeLens",
          {
            event = { "InsertLeave", "BufEnter" },
            desc = "Refresh codelens (buffer)",
            callback = function(args)
              if require("astrolsp").config.features.codelens then
                vim.lsp.codelens.enable(true, { bufnr = args.buf })
              end
            end,
          },
        },
      },
      mappings = {
        n = {
          gl = { function() vim.diagnostic.open_float() end, desc = "Hover diagnostics" },
          gd = { function() Snacks.picker.lsp_definitions() end, desc = "Goto Definition" },
          gD = { function() Snacks.picker.lsp_declarations() end, desc = "Goto Declaration" },
          gr = { function() Snacks.picker.lsp_references() end, nowait = true, desc = "References" },
          gI = { function() Snacks.picker.lsp_implementations() end, desc = "Goto Implementation" },
          gy = { function() Snacks.picker.lsp_type_definitions() end, desc = "Goto T[y]pe Definition" },

          ["<A-k>"] = {
            function()
              if vim.bo.filetype == "rust" then
                vim.cmd.RustLsp { "hover", "actions" }
              else
                vim.lsp.buf.hover { border = "rounded" }
              end
            end,
            desc = "Hover",
          },

          ["<Leader>ls"] = {
            function() Snacks.picker.lsp_symbols() end,
            desc = "Symbols",
          },
          ["<Leader>lS"] = {
            function() Snacks.picker.lsp_workspace_symbols() end,
            desc = "Workspace Symbols",
          },
          ["<Leader>lc"] = {
            function() Snacks.picker.lsp_config() end,
            desc = "Lsp Config",
          },
        },
      },
    },
  },

  {
    "Mythos-404/xmake.nvim",
    version = "^3",
    lazy = true,
    event = "BufReadPost",
    config = true,
  },
}
