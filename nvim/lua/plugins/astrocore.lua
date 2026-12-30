-- AstroCore provides a central place to modify mappings, vim options, autocommands, and more!
-- Configuration documentation can be found with `:h astrocore`

local home = vim.fn.expand "~"

local function is_agentic_win(win)
  if vim.w[win].agentic_bufnr ~= nil then return true end
  local buf = vim.api.nvim_win_get_buf(win)
  return vim.bo[buf].filetype:match "^Agentic" ~= nil
end

local function set_global_mark(mark)
  if is_agentic_win(vim.api.nvim_get_current_win()) then return end
  vim.cmd("normal! m" .. mark)
end

local function jump_global_mark(mark)
  if is_agentic_win(vim.api.nvim_get_current_win()) then
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      if not is_agentic_win(win) and vim.api.nvim_win_get_config(win).relative == "" then
        vim.api.nvim_set_current_win(win)
        break
      end
    end
  end
  vim.cmd("normal! `" .. mark)
end

local function save_terminal_window_state(input)
  vim.w.terminal_window_state = {
    buffer = vim.api.nvim_get_current_buf(),
    input = input,
    view = vim.fn.winsaveview(),
  }
end

---@type LazySpec
return {
  "AstroNvim/astrocore",
  ---@type AstroCoreOpts
  opts = {
    rooter = {
      ignore = {
        servers = {},
        dirs = {
          "~/work_space/demo_code/*",
        },
      },
    },
    features = {
      large_buf = {
        size = 1.5 * 1024 * 1024,
        lines = 100000,
        enabled = function(bufnr) return vim.bo[bufnr].filetype ~= "AgenticChat" end,
      },
      autopairs = true,
      cmp = true,
      highlighturl = true,
      notifications = true,
    },
    diagnostics = {
      virtual_text = false,
      underline = true,
    },
    options = {
      opt = {
        relativenumber = false,
        number = true,
        spell = false,
        signcolumn = "yes",
        wrap = true,
        linebreak = true,
        cmdheight = 0,
        mouse = "a",
        cursorline = false,
        clipboard = "unnamedplus",
        guifont = "LXGW WenKai,0xProto,Hack_Nerd_Font:h12",
      },
    },
    commands = {
      MarkdownPreview = {
        function() require("commands.markdown").preview() end,
        desc = "Open the current Markdown file in Edge",
      },
      Noxe = {
        function(command) require("commands.noxe").command_create(command) end,
        desc = "Create and open a dated diary",
        nargs = "*",
      },
      NoxeEdit = {
        function() require("commands.noxe").edit_latest() end,
        desc = "Open the most recently modified diary",
      },
    },
    mappings = {
      n = {
        ["<LocalLeader>p"] = {
          function() require("commands.prompts").select() end,
          desc = "Copy prompt from directory",
        },
        ["<Leader>yp"] = {
          function()
            if vim.api.nvim_buf_get_name(0) == "" or vim.bo.buftype ~= "" then return end
            vim.fn.setreg("+", vim.fn.expand "%:p" .. ":" .. vim.fn.line ".", "v")
          end,
          desc = "Copy file path and line number",
        },
        -- 禁用 AstroNvim 默认的 <C-Q> 强制关闭窗口，键名与上游保持一致
        ["<C-Q>"] = false,

        -- 光标位移
        ["<S-Right>"] = { "<Left>" },
        ["L"] = { "5l" },
        ["H"] = { "5h" },
        ["J"] = { "5j" },
        ["K"] = { "5k" },
        ["mj"] = { function() set_global_mark "J" end, desc = "Set global mark J" },
        ["mk"] = { function() set_global_mark "K" end, desc = "Set global mark K" },
        ["gj"] = { function() jump_global_mark "J" end, desc = "Jump to global mark J" },
        ["gk"] = { function() jump_global_mark "K" end, desc = "Jump to global mark K" },

        -- 行位移
        ["<A-S-j>"] = { ":m .+1<CR>==" },
        ["<A-S-k>"] = { ":m .-2<CR>==" },
        ["<A-j>"] = { "<S-j>" },

        -- buf 位移
        ["<A-o>"] = { "<C-^>" },

        -- 按范围删除
        ["c"] = { '"dc' },
        ["C"] = { '"dc' },
        ["x"] = { '"_x' },
        ["X"] = { "dd" },
        ["d"] = { '"_d' },
        ["D"] = { '"_D' },
        ["dL"] = { '"_d$' },
        ["dH"] = { '"_d^' },

        -- 按文本对象删除
        ["cb"] = { '"_cib' },
        ["ci"] = { '"_ciB' },
        ["cw"] = { '"_ciw' },
        ["cs"] = { '"_ci"' },
        ["c'"] = { "\"_ci'" },
        ["c["] = { '"_ci[' },
        ["c,"] = { '"_ci<' },
        ["c4"] = { '"_F$lvf$h"_di' },

        ["db"] = { 'vi("_d' },
        ["di"] = { 'vi{"_d' },
        ["dw"] = { '"_diw' },
        ["ds"] = { 'vi""_d' },
        ["d'"] = { "vi'\"_d" },
        ["d["] = { 'vi["_d' },
        ["d,"] = { 'vi<"_d' },
        ["d4"] = { '"_F$lvf$h"_d' },

        ["Db"] = { '"tyi(da(h"tp' },
        ["D9"] = { '"tyi(da(h"tp' },
        ["Ds"] = { '"tyi"da"h"tp' },
        ["D'"] = { "\"tyi'da'h\"tp" },
        ["D["] = { '"tyi[da[h"tp' },
        ["Di"] = { '"tyi{da{h"tp' },
        ["<BS>"] = { '%"_x``"_x' },

        -- Buffer 管理
        ["<Leader>C"] = false,
        ["<A-c>"] = { function() require("astrocore.buffer").close() end, desc = "Close buffer" },
        ["<A-C>"] = { function() require("astrocore.buffer").close_all(true) end, desc = "Close all buffers" },
        ["<A-h>"] = {
          function() require("astrocore.buffer").nav(-vim.v.count1) end,
          desc = "Previous Buffer",
        },
        ["<A-l>"] = {
          function() require("astrocore.buffer").nav(vim.v.count1) end,
          desc = "Next Buffer",
        },

        ["<Leader>b"] = { desc = "Buffer" },
        ["<Leader>bh"] = {
          function() require("astrocore.buffer").close_left() end,
          desc = "Close all buffers to the left",
        },
        ["<Leader>br"] = false,
        ["<Leader>bl"] = {
          function() require("astrocore.buffer").close_right() end,
          desc = "Close all buffers to the right",
        },

        -- 添加标点、括号
        ["<A-;>"] = { "$a;<ESC>" },
        ["<A-,>"] = { "$a,<ESC>" },
        ["<A-.>"] = { "lbi<<ESC>ea><ESC>" },
        ["<A-s>"] = { 'lbi"<ESC>ea"<ESC>' },
        ["<A-i>"] = { "lbi{<ESC>ea}<ESC>" },
        ["<A-'>"] = { "lbi'<ESC>ea'<ESC>" },
        ["<A-b>"] = { "lbi(<ESC>ea)<ESC>" },
        ["<A-9>"] = { "lbi(<ESC>ea)<ESC>" },
        ["<A-[>"] = { "lbi[<ESC>ea]<ESC>" },
        ["<A-7>"] = "mtbi&<Esc>`t",
        ["<A-8>"] = "mtbi*<Esc>`t",

        -- 复制
        ["yL"] = { "y$" },
        ["yw"] = { "byw" },
        ["yib"] = { "yi(" },
        ["yis"] = { 'yi"' },
        ["yii"] = { "yi{" },
        ["yi4"] = { "F$lvf$hy" },

        -- 其它
        ["<C-a>"] = { "gg^vG$" },
        ["<A-a>"] = { "<C-a>" },
        ["<A-d>"] = { "<C-x>" },
        ["<A-f>"] = { "/<C-r>+<CR>" },
        ["<S-Enter>"] = "mto<Esc>`t",
        ["<Leader>h"] = false,
        ["<Leader>E"] = {
          function()
            if vim.bo.filetype == "neo-tree" then
              vim.cmd.wincmd "p"
            else
              vim.cmd.Neotree "focus"
            end
          end,
          desc = "Toggle Explorer Focus",
        },
        ["zh"] = { "zc", desc = "Close fold under cursor" },
        ["zl"] = { "zo", desc = "Open fold under cursor" },

        -- 保存
        ["<Leader>W"] = {
          function()
            vim.lsp.buf.format(require("astrolsp").format_opts)
            vim.cmd "w!"
          end,
          desc = "Save with format",
        },
        ["<Leader>w"] = { "<cmd>w!<cr>", desc = "Save" },

        ["<Leader>n"] = { "", desc = "Neo-tree" },
        ["<Leader>nh"] = { "<cmd>Neotree " .. home .. "/<CR>", desc = "Home" },
        ["<Leader>nw"] = { "<cmd>Neotree " .. home .. "/work_space/<CR>", desc = "Work dir" },
        ["<Leader>np"] = { "<cmd>Neotree dir=" .. home .. "/work_space/my_notes/Work/prompt<CR>", desc = "Prompt dir" },
        ["<Leader>nc"] = { "<cmd>Neotree " .. home .. "/.config/nvim/<CR>", desc = "Config dir" },
        ["<Leader>nn"] = { "<cmd>Neotree dir=%:p:h<CR>", desc = "Current dir" },

        ["<A-w>"] = { "<C-w>w", desc = "Switch windows" },
        ["<Leader>o"] = { function() require("aerial").toggle() end, desc = "Symbols outline" },

        -- 打开终端
        ["<A-4>"] = {
          function()
            local dir = tostring(vim.fn.expand "%:p:h")
            local cd_cmd = "cd " .. vim.fn.shellescape(dir)
            require("toggleterm").exec(cd_cmd, 3, nil, nil, "float", "Term3", false, true)
          end,
          desc = "ToggleTerm current dir",
        },
        ["<A-5>"] = { "<cmd>4ToggleTerm size=10 direction=horizontal<CR>", desc = "ToggleTerm horizontal split" },
        ["<A-3>"] = { "<cmd>3ToggleTerm direction=float<CR>", desc = "ToggleTerm float" },
        ["<A-2>"] = { "<cmd>2ToggleTerm size=10 direction=horizontal<CR>", desc = "ToggleTerm horizontal split" },
        ["<A-1>"] = { "<cmd>1ToggleTerm size=50 direction=vertical<CR>", desc = "ToggleTerm vertical split" },

        ["<Leader>fH"] = {
          function() require("snacks").picker.highlights() end,
          desc = "Snacks highlights",
        },

        ["<Leader><CR>"] = { "mmo<Esc>`m" },
      },
      i = {
        ["<S-Right>"] = { "<Left>" },

        ["jj"] = { "<Esc>" },
        ["jk"] = { "<Esc>" },

        ["<A-S-j>"] = { "<Esc>:m .+1<CR>==gi" },
        ["<A-S-k>"] = { "<Esc>:m .-2<CR>==gi" },

        ["<A-;>"] = { "<ESC>$a;" },
        ["<A-s>"] = { '<ESC>lbi"<ESC>ea"' },
        ["<A-i>"] = { "<ESC>lbi{<ESC>ea}" },
        ["<A-9>"] = { "<ESC>lbi(<ESC>ea)" },
        ["<A-'>"] = { "<ESC>lbi'<ESC>ea'" },
        ["<A-[>"] = { "<ESC>lbi[<ESC>ea]" },
        ["<A-,>"] = { "<ESC>lbi<<ESC>ea>" },
        ["<A-->"] = { "->" },
        ["<A-=>"] = { "=>" },

        ["<C-h>"] = { "<Esc>gh" },
        ["<C-l>"] = { "<Esc>lgh" },

        ["<A-h>"] = { "<cmd>lua require('luasnip').jump(-1)<Cr>" },
        ["<A-l>"] = { "<cmd>lua require('luasnip').jump(1)<Cr>" },
      },
      x = {
        ["<LocalLeader>p"] = { function() require("commands.prompts").select() end, desc = "Copy prompt from directory" },
        ["<Leader>yp"] = { function() require("commands.copy_path").copy() end, desc = "Copy wrapped path" },
      },
      v = {
        -- 移动行
        ["<A-S-j>"] = { ":m .+1<CR>==" },
        ["<A-S-k>"] = { ":m .-2<CR>==" },

        -- 光标位移
        ["<S-Right>"] = { "<Left>" },
        ["L"] = { "5l" },
        ["H"] = { "5h" },
        ["J"] = { "5j" },
        ["K"] = { "5k" },

        ["<C-a>"] = { "<ESC>gg" },
        ["<A-a>"] = { "<C-a>" },

        -- 复制与删除
        ["X"] = { "D" },
        ["d"] = { '"_d' },
        ["D"] = { '"_D' },
        ["p"] = { '"_dP' },

        -- 添加标点、括号
        ["<A-s>"] = { '"-xi""<Esc>"-P' },
        ["<A-i>"] = { '"-xi{}<Esc>"-P' },
        ["<A-'>"] = { "\"-xi''<Esc>\"-P" },
        ["<A-b>"] = { '"-xi()<Esc>"-P' },
        ["<A-[>"] = { '"-xi[]<Esc>"-P' },
        ["<A-.>"] = { '"-xi<><Esc>"-P' },
        ["<A-8>"] = { '"-xi**<Esc>"-P' },
        ["<A-4>"] = { '"-xi$$<Esc>"-P' },
      },
      t = {
        ["<S-Right>"] = { "<Left>" },

        -- 关闭终端
        ["<A-4>"] = { function() require("toggleterm").exec("exit", 3) end, desc = "ToggleTerm float" },
        ["<A-3>"] = { "<cmd>3ToggleTerm direction=float<cr>", desc = "ToggleTerm float" },
        ["<A-2>"] = { "<cmd>2ToggleTerm size=10 direction=horizontal<cr>", desc = "ToggleTerm horizontal split" },
        ["<A-1>"] = { "<cmd>1ToggleTerm size=50 direction=vertical<cr>", desc = "ToggleTerm vertical split" },
        ["<C-q>"] = { "<c-\\><c-n>", desc = "Back normal mode" },
      },
      s = {
        ["p"] = { "p" },
        ["d"] = { "d" },
        ["D"] = { "D" },
        ["<BS>"] = { "<BS>i" },
        ["<C-l>"] = { "<Right>" },
        ["<C-h>"] = { "<Left>" },

        ["<A-h>"] = { "<cmd>lua require('luasnip').jump(-1)<Cr>" },
        ["<A-l>"] = { "<cmd>lua require('luasnip').jump(1)<Cr>" },
      },
    },
    autocmds = {
      terminal_window_views = {
        {
          event = "WinLeave",
          desc = "Save terminal view and mode per window",
          callback = function()
            if vim.bo.buftype ~= "terminal" then return end
            local state = vim.w.terminal_window_state
            local input = vim.fn.mode() == "t"
              or (state and state.buffer == vim.api.nvim_get_current_buf() and state.input)
            save_terminal_window_state(input == true)
          end,
        },
        {
          event = "TermEnter",
          desc = "Remember terminal input mode in the current window",
          callback = function() save_terminal_window_state(true) end,
        },
        {
          event = "TermLeave",
          desc = "Remember terminal Normal mode after focus settles",
          callback = function()
            local win, buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
            -- Mouse window changes leave input mode before WinLeave runs.
            vim.schedule(function()
              if
                vim.api.nvim_get_current_win() == win
                and vim.api.nvim_get_current_buf() == buf
                and vim.fn.mode() ~= "t"
              then
                save_terminal_window_state(false)
              end
            end)
          end,
        },
        {
          event = "WinEnter",
          desc = "Restore terminal view and mode per window",
          callback = function(args)
            if vim.bo.buftype ~= "terminal" then return end
            local state = vim.w.terminal_window_state
            if not state or state.buffer ~= vim.api.nvim_get_current_buf() then return end
            if state.input then
              vim.cmd.startinsert()
            else
              local win = vim.api.nvim_get_current_win()
              local function restore_view()
                if not vim.api.nvim_win_is_valid(win) or vim.api.nvim_win_get_buf(win) ~= state.buffer then return end
                vim.api.nvim_win_call(win, function() vim.fn.winrestview(state.view) end)
              end
              -- Restore after the terminal input loop finishes resetting its cursor.
              if vim.fn.mode() == "t" then
                vim.api.nvim_create_autocmd("TermLeave", {
                  buffer = state.buffer,
                  group = args.group,
                  once = true,
                  callback = restore_view,
                })
              else
                restore_view()
              end
              vim.cmd.stopinsert()
            end
          end,
        },
      },
    },
  },
}
