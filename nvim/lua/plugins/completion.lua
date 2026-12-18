---@type LazySpec
return {
  {
    "saghen/blink.cmp",
    dependencies = { "Kaiser-Yang/blink-cmp-dictionary" },
    opts = function(_, opts)
      opts.sources.default = require("astrocore").list_insert_unique(opts.sources.default, { "dictionary" })
      opts.sources.providers = opts.sources.providers or {}
      opts.sources.providers.dictionary = {
        name = "English",
        module = "blink-cmp-dictionary",
        min_keyword_length = 3,
        max_items = 20,
        score_offset = -5,
        opts = {
          dictionary_files = { "/usr/share/dict/words" },
          get_documentation = function() return nil end,
        },
      }
      opts.keymap["<Tab>"] = { "select_and_accept", "fallback" }
      opts.keymap["<C-n>"] = { "select_next" }
      opts.keymap["<C-p>"] = { "select_prev" }
      opts.keymap["<C-m>"] = { "select_and_accept" }
    end,
  },

  {
    "L3MON4D3/LuaSnip",
    config = function()
      local luasnip = require "luasnip"
      luasnip.filetype_extend("javascript", { "javascriptreact" })

      require("luasnip.loaders.from_lua").lazy_load { paths = { "./snippets/luasnippets" } }
      require("luasnip.loaders.from_vscode").lazy_load { paths = { "/snippets/vscode/" }, exclude = { "rust" } }
    end,
  },

  {
    "windwp/nvim-autopairs",
    config = function(plugin, opts)
      require "astronvim.plugins.configs.nvim-autopairs"(plugin, opts)
      local npairs = require "nvim-autopairs"
      local Rule = require "nvim-autopairs.rule"
      local cond = require "nvim-autopairs.conds"

      npairs.add_rules {
        -- 注释
        Rule("/* ", " */", { "c", "cpp", "css", "javascript", "php", "rust", "typst" }):with_pair(
          cond.not_inside_quote()
        ),
        Rule("//", " ", { "c", "cpp", "javascript", "php", "rust", "typst" })
          :with_pair(cond.not_inside_quote())
          :replace_endpair(function(rule_opts)
            local prev_2char = rule_opts.line:sub(rule_opts.col - 2, rule_opts.col - 1)
            if prev_2char:match "^/" then
              return "<bs><bs>// "
            elseif prev_2char:match "^%S" then
              return "<bs><bs> // "
            else
              return "<bs><bs>// "
            end
          end)
          :set_end_pair_length(0),
        Rule("// /", "", { "rust" })
          :with_pair(cond.not_inside_quote)
          :replace_endpair(function() return "<bs><bs>/ " end)
          :set_end_pair_length(0),
        Rule("// !", "", { "rust" })
          :with_pair(cond.not_inside_quote)
          :replace_endpair(function() return "<bs><bs>! " end)
          :set_end_pair_length(0),
        Rule("#", "", { "python" })
          :with_pair(cond.not_inside_quote())
          :replace_endpair(function(rule_opts)
            local prev_2char = rule_opts.line:sub(rule_opts.col - 2, rule_opts.col - 1)
            if prev_2char == "" or prev_2char == "  " then
              return " "
            elseif prev_2char:match "#" then
              return ""
            elseif prev_2char:match "%S%s" then
              return "<bs> # "
            elseif prev_2char:match "%S$" then
              return "<bs>  # "
            else
              return ""
            end
          end)
          :set_end_pair_length(0),
        Rule("<>", "", { "rust", "cpp", "c", "html", "lua" }):with_pair(cond.none):set_end_pair_length(1),
        Rule("||", "", { "rust" }):with_pair(cond.none):set_end_pair_length(1),
        Rule("\\t", "", { "c", "cpp", "php", "python" })
          :with_pair(cond.not_inside_quote())
          :replace_endpair(function() return "<bs><bs>'\\t'" end)
          :set_end_pair_length(0),
        Rule("$", "", { "typst", "tex", "latex" }):with_cr(cond.none),
        Rule("$$", "", { "typst", "tex", "latex" }):with_pair(cond.none):set_end_pair_length(1),
        Rule('""', "", { "typst", "tex", "latex" }):with_pair(cond.none):set_end_pair_length(1),
        Rule("''", "", { "typst", "tex", "latex" }):with_pair(cond.none):set_end_pair_length(1),
        Rule("**", "", { "typst", "tex", "latex" }):with_pair(cond.none):set_end_pair_length(1),
        Rule("__", "", { "typst", "tex", "latex" }):with_pair(cond.none):set_end_pair_length(1),
      }
    end,
  },
}
