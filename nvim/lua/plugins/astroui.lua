-- AstroUI provides the basis for configuring the AstroNvim User Interface
-- Configuration documentation can be found with `:h astroui`

local dark_themes = {
  "tokyonight-moon",
  "tokyonight-storm",
  "tokyonight-night",
  "catppuccin-macchiato",
  "catppuccin-frappe",
  "catppuccin-mocha",
  "duskfox",
  "nightfox",
  "terafox",
  "carbonfox",
  "rose-pine-moon",
  "rose-pine-main",
  "everforest",
  "kanagawa-wave",
  "kanagawa-dragon",
  "solarized-osaka",
  "astrodark",
  "astromars",
}

local function choose_daily_dark_theme(themes)
  vim.opt.background = "dark"
  -- 使用当天日期作为随机种子，保证同一天打开配色一致、每天自动轮换
  math.randomseed(tonumber(os.date "%Y%m%d"))
  return themes[math.random(#themes)]
end

---@type LazySpec
return {
  {
    "AstroNvim/astroui",
    ---@type AstroUIOpts
    opts = {
      colorscheme = choose_daily_dark_theme(dark_themes),
      highlights = {
        init = {
          LspInlayHint = { fg = "#848cb5" },

          -- Normal
          Normal = { bg = "none" },
          SignColumn = { bg = "none" },
          FoldColumn = { bg = "none" },
          NormalFloat = { bg = "none" },
          NormalNC = { bg = "none" },
          NormalSB = { bg = "none" },
          FloatBorder = { bg = "none" },
          FloatTitle = { bg = "none" },
          -- WinBar
          WinBar = { bg = "none" },
          WinSeparator = { bg = "none" },
          WinBarNC = { bg = "none" },
          WhichKeyFloat = { bg = "none" },
          -- Snacks
          SnacksBorder = { bg = "none" },
          SnacksPromptTitle = { bg = "none" },
          SnacksPromptBorder = { bg = "none" },
          SnacksNormal = { bg = "none" },
          -- Diagnostics
          DiagnosticVirtualTextHint = { bg = "none" },
          DiagnosticVirtualTextWarn = { bg = "none" },
          DiagnosticVirtualTextInfo = { bg = "none" },
          DiagnosticVirtualTextError = { bg = "none" },
          -- NeoTree
          NeoTreeNormal = { bg = "none" },
          NeoTreeNormalNC = { bg = "none" },
          NeoTreeTabInactive = { bg = "none" },
          NeoTreeTabSeperatorActive = { bg = "none" },
          NeoTreeTabSeperatorInactive = { bg = "none" },
          MiniTabLineFill = { bg = "none" },
          -- StatusLine
          StatusLine = { bg = "none" },
          StatusLineNC = { bg = "none" },
          StatusLineTerm = { bg = "none" },
          StatusLineTermNC = { bg = "none" },
          VertSplit = { bg = "none" },
          -- QuickFixLine
          QuickFixLine = { bg = "none" },
          -- TabLine
          TabLine = { bg = "none" },
          TabLineSel = { bg = "none" },
          TabLineFill = { bg = "none" },
          -- Cursor
          CursorLineNr = { bg = "none" },
          CursorLine = { bg = "none" },
          ColorColumn = { bg = "none" },
          -- Search
          Search = { fg = "red" },
          IncSearch = { fg = "red" },
          -- Agentic
          AgenticTitle = { fg = "#7aa2f7", bg = "none", bold = true },
          AgenticStatusPending = { fg = "#bb9af7", bg = "#28223d", bold = true },
          AgenticStatusCompleted = { fg = "#9ece6a", bg = "#1f3024", bold = true },
          AgenticStatusFailed = { fg = "#f7768e", bg = "#3b2029", bold = true },
          AgenticPermissionButtonAllow = { fg = "#9ece6a", bg = "#1f3024", bold = true },
          AgenticPermissionButtonReject = { fg = "#f7768e", bg = "#3b2029", bold = true },
          AgenticPermissionButtonInactive = { fg = "#848cb5", bg = "#24283b" },
          -- RenderMarkdown (柔和标题底条与代码底色，避免未适配主题回退到 DiffDelete 暗红底)
          RenderMarkdownH1Bg = { bg = "#242d4a" },
          RenderMarkdownH2Bg = { bg = "#2f2a24" },
          RenderMarkdownH3Bg = { bg = "#243028" },
          RenderMarkdownH4Bg = { bg = "#1e2f36" },
          RenderMarkdownH5Bg = { bg = "#2b253d" },
          RenderMarkdownH6Bg = { bg = "#2a2738" },
          RenderMarkdownCode = { bg = "#1f2335" },
          RenderMarkdownCodeInline = { bg = "#292e42" },
        },
      },
      icons = {
        ActiveLSP = "",
        ActiveTS = " ",
        BufferClose = "",
        DapBreakpoint = "",
        DapBreakpointCondition = "",
        DapBreakpointRejected = "",
        DapLogPoint = "",
        DapStopped = "",
        DefaultFile = "",
        Diagnostic = "",
        DiagnosticError = "",
        DiagnosticHint = "",
        DiagnosticInfo = "",
        DiagnosticWarn = "",
        Ellipsis = "",
        FileModified = "",
        FileReadOnly = "",
        FoldClosed = "",
        FoldOpened = "",
        FolderClosed = "",
        FolderEmpty = "",
        FolderOpen = "",
        Git = "",
        GitAdd = "",
        GitBranch = "",
        GitChange = "",
        GitConflict = "",
        GitDelete = "",
        GitIgnored = "",
        GitRenamed = "",
        GitStaged = "",
        GitUnstaged = "",
        GitUntracked = "",
        LSPLoaded = "",
        MacroRecording = "",
        Paste = "",
        Search = "",
        Selected = "",
        TabClose = "",
        LSPLoading1 = "⠋",
        LSPLoading2 = "⠙",
        LSPLoading3 = "⠹",
        LSPLoading4 = "⠸",
        LSPLoading5 = "⠼",
        LSPLoading6 = "⠴",
        LSPLoading7 = "⠦",
        LSPLoading8 = "⠧",
        LSPLoading9 = "⠇",
        LSPLoading10 = "⠏",
      },
    },
  },

  { "folke/tokyonight.nvim" },
  { "rose-pine/neovim", name = "rose-pine" },
  { "EdenEast/nightfox.nvim" },
  { "catppuccin/nvim", name = "catppuccin", priority = 1000 },
  { "sainnhe/everforest" },
  { "rebelot/kanagawa.nvim" },
  { "craftzdog/solarized-osaka.nvim" },

  {
    "nvim-neo-tree/neo-tree.nvim",
    opts = {
      -- 避免跨目录定位时，Nui 确认框与 Neo-tree 分屏同时打开。
      use_popups_for_input = false,
    },
  },
}
