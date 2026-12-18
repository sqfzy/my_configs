-- Rust-specific LSP, rustaceanvim, keymaps, and autocmds.

local rust_settings = {
  ["rust-analyzer"] = {
    check = {
      command = "clippy",
      extraArgs = {
        "--no-deps",
      },
    },
    checkOnSave = false,
    files = {
      excludeDirs = {
        ".direnv",
        ".git",
        "target",
      },
    },
    completion = {
      snippets = {
        custom = vim.empty_dict(),
      },
    },
    inlayHints = {
      closureCaptureHints = {
        enable = true,
      },
      discriminantHints = {
        enable = true,
      },
      lifetimeElisionHints = {
        enable = true,
      },
    },
    lens = {
      references = {
        adt = {
          enable = true,
        },
        enumVariant = {
          enable = true,
        },
        method = {
          enable = true,
        },
        trait = {
          enable = true,
        },
      },
    },
    cargo = {
      extraEnv = { CARGO_PROFILE_RUST_ANALYZER_INHERITS = "dev" },
      extraArgs = { "--profile", "rust-analyzer" },
      allFeatures = true,
    },
  },
}

local function get_floating_win_id()
  for _, win in pairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.api.nvim_win_get_config(win).relative ~= "" then return win end
  end
  return nil
end

---@type LazySpec
return {
  {
    "AstroNvim/astrocore",
    ---@type AstroCoreOpts
    opts = {
      autocmds = {
        rust_analyzer_single_client = {
          {
            event = "LspAttach",
            desc = "Keep one rust-analyzer client per Rust buffer",
            callback = function(args)
              local client = vim.lsp.get_client_by_id(args.data.client_id)
              if not client or client.name ~= "rust-analyzer" then return end

              -- LspAttach runs before Neovim finishes attaching the client.
              vim.schedule(function()
                local bufnr = args.buf
                local clients = vim.lsp.get_clients { bufnr = bufnr, name = "rust-analyzer" }
                if #clients < 2 then return end

                -- rustaceanvim can add a project to another client's workspace.
                -- Prefer the closest client root that actually contains the file.
                local filename = vim.api.nvim_buf_get_name(bufnr)
                local path = vim.uv.fs_realpath(filename) or filename
                local keep, root_length
                for _, candidate in ipairs(clients) do
                  local root = candidate.root_dir
                  local length = root and vim.fs.relpath(root, path) and #root or 0
                  if not keep or length > root_length or (length == root_length and candidate.id < keep.id) then
                    keep, root_length = candidate, length
                  end
                end
                for _, other in ipairs(clients) do
                  if other.id ~= keep.id then vim.lsp.buf_detach_client(bufnr, other.id) end
                end
              end)
            end,
          },
        },
        rust_hover_close = {
          {
            event = "WinEnter",
            desc = "Close Rust hover actions with Alt+K",
            callback = function()
              if vim.w["rust-analyzer-hover-actions"] then
                vim.keymap.set("n", "<A-k>", "<Cmd>close<CR>", {
                  buffer = true,
                  silent = true,
                  desc = "Close Rust hover",
                })
              end
            end,
          },
        },
      },
    },
  },

  {
    "AstroNvim/astrolsp",
    ---@type AstroLSPOpts
    opts = {
      ---@diagnostic disable: missing-fields
      config = {
        rust_analyzer = {
          settings = rust_settings,
          root_dir = function(fname)
            local root_dir = vim.fs.root(fname, { "Cargo.toml", "rust-project.json" })
            if root_dir and root_dir:find "demo_code" then return nil end
            return root_dir
          end,
          single_file_support = true,
        },
      },
      on_attach = function(client, bufnr)
        if client.name ~= "rust_analyzer" and client.name ~= "rust-analyzer" then return end

        vim.keymap.set(
          "n",
          "<A-k>",
          function() vim.cmd.RustLsp { "hover", "actions" } end,
          { silent = true, buffer = bufnr }
        )

        vim.keymap.set("n", "<Leader>W", function()
          vim.lsp.buf.format(require("astrolsp").format_opts)
          vim.cmd "w!"
          vim.cmd.RustLsp "flyCheck"
        end, { silent = true, buffer = bufnr, desc = "Save and check" })

        vim.keymap.set("n", "gL", function()
          local float_win_id = get_floating_win_id()
          if float_win_id then
            vim.api.nvim_set_current_win(float_win_id)
          else
            vim.cmd.RustLsp { "explainError", "current" }
          end
        end, { silent = true, buffer = bufnr, desc = "Explain Error or Enter Floating Window" })

        vim.keymap.set(
          "n",
          "<A-j>",
          function() vim.cmd.RustLsp "joinLines" end,
          { silent = true, buffer = bufnr, desc = "Join Lines" }
        )

        vim.keymap.set(
          "n",
          "<leader>le",
          function() vim.cmd.RustLsp "expandMacro" end,
          { silent = true, buffer = bufnr, desc = "Expand Macro" }
        )

        vim.keymap.set("n", "<leader>ld", function()
          local float_win_id = get_floating_win_id()
          if float_win_id then
            vim.api.nvim_set_current_win(float_win_id)
          else
            vim.cmd.RustLsp { "renderDiagnostic", "current" }
          end
        end, { silent = true, buffer = bufnr, desc = "Render Diagnostic" })

        vim.keymap.set(
          "n",
          "<leader>lg",
          function() vim.cmd.RustLsp { "crateGraph", "[backend]", "[output]" } end,
          { silent = true, buffer = bufnr, desc = "Crate Graph" }
        )

        vim.keymap.set(
          "n",
          "<leader>lt",
          function() vim.cmd.RustLsp "syntaxTree" end,
          { silent = true, buffer = bufnr, desc = "Syntax Tree" }
        )

        vim.keymap.set(
          "n",
          "<leader>lC",
          function() vim.cmd.RustLsp "flyCheck" end,
          { silent = true, buffer = bufnr, desc = "Fly Check" }
        )

        vim.keymap.set(
          "n",
          "<leader>lH",
          function() vim.cmd.RustLsp { "view", "hir" } end,
          { silent = true, buffer = bufnr, desc = "View HIR" }
        )

        vim.keymap.set(
          "n",
          "<leader>lM",
          function() vim.cmd.RustLsp { "view", "mir" } end,
          { silent = true, buffer = bufnr, desc = "View MIR" }
        )
      end,
    },
  },

  {
    "mrcjkb/rustaceanvim",
    opts = function(_, opts)
      -- nvim-lspconfig's command list replaces rustaceanvim's defaults when merged.
      -- Restore the command required for Go to Type actions in Rust hover windows.
      opts.server = opts.server or {}
      local capabilities = opts.server.capabilities or {}
      local commands = vim.tbl_get(capabilities, "experimental", "commands", "commands")
      opts.server.capabilities = vim.tbl_deep_extend("force", capabilities, {
        experimental = {
          commands = {
            commands = require("astrocore").list_insert_unique(commands, { "rust-analyzer.gotoLocation" }),
          },
        },
      })
      opts.tools = opts.tools or {}
      opts.tools.float_win_config = {
        border = "rounded",
        auto_focus = false, -- 禁止自动聚焦到浮窗
      }
    end,
  },
}
