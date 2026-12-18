---@type LazySpec
return {
  "folke/sidekick.nvim",
  dependencies = { "folke/snacks.nvim" },
  cmd = "Sidekick",
  opts = {
    nes = { enabled = false },
    copilot = { status = { enabled = false } },
    cli = {
      mux = { enabled = false },
    },
  },
  config = function(_, opts)
    require("sidekick").setup(opts)
    -- setup merges tool defaults, so restrict the final tool list afterwards.
    require("sidekick.config").cli.tools = {
      codex = {
        cmd = {
          "codex-sessions-mcp",
          "terminal",
          "-c",
          require("commands.codex_titles").title_config,
        },
      },
    }
    require("commands.codex_sessions").setup()
  end,
  keys = {
    { "<Leader>a", nil, desc = "AI/Codex" },
    {
      "<Leader>an",
      function() require("commands.codex_sessions").new() end,
      desc = "New Codex session",
    },
    {
      "<Leader>aa",
      function() require("commands.codex_sessions").select() end,
      desc = "Select Codex session",
    },
    {
      "<Leader>ac",
      function() require("commands.codex_sessions").toggle() end,
      desc = "Toggle Codex",
    },
    {
      "<Leader>af",
      function() require("commands.codex_sessions").focus() end,
      desc = "Focus Codex",
    },
    {
      "<Leader>ab",
      function() require("commands.codex_sessions").send { msg = "{file}" } end,
      desc = "Send current file to Codex",
    },
    {
      "<Leader>as",
      function() require("commands.codex_sessions").send { msg = "{selection}" } end,
      mode = "x",
      desc = "Send selection to Codex",
    },
    {
      "<Leader>ap",
      function() require("commands.codex_prompts").select() end,
      mode = { "n", "x" },
      desc = "Copy Codex prompt",
    },
  },
}
