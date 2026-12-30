---@type LazySpec
return {
  {
    "AstroNvim/astrolsp",
    opts = {
      config = {
        marksman = {
          root_dir = function(bufnr, on_dir)
            local root = vim.fs.root(bufnr, { ".marksman.toml", ".git" })
            -- This Git root contains many independent projects and generated reports.
            if root ~= vim.fn.expand "~/work_space" then on_dir(root) end
          end,
        },
      },
    },
  },
  {
    "WhoIsSethDaniel/mason-tool-installer.nvim",
    optional = true,
    opts = function(_, opts)
      opts.ensure_installed = require("astrocore").list_insert_unique(opts.ensure_installed, { "prettier" })
    end,
  },
  {
    "HakonHarnes/img-clip.nvim",
    ft = "markdown",
    cmd = { "PasteImage", "ImgClipDebug", "ImgClipConfig" },
    opts = {
      default = {
        dir_path = "assets",
        relative_to_current_file = true,
        use_absolute_path = false,
        relative_template_path = true,
      },
      filetypes = {
        markdown = {
          copy_images = true,
        },
      },
    },
    keys = {
      { "<Leader>mi", "<Cmd>PasteImage<CR>", ft = "markdown", desc = "Paste Markdown image" },
    },
  },
  {
    "MeanderingProgrammer/render-markdown.nvim",
    opts = {
      file_types = { "markdown", "AgenticChat" },
      anti_conceal = { enabled = false },
      -- 规避 Neovim 0.13.0 (#43290) 在 AgenticChat 上因 virt_lines 触发的 SIGSEGV
      overrides = {
        filetype = {
          AgenticChat = {
            pipe_table = { border_enabled = false },
          },
        },
      },
    },
  },
}
