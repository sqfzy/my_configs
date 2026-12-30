local session_status = {}
local defaults_path = vim.fn.stdpath "state" .. "/agentic_defaults.json"

local function load_saved_defaults()
  if vim.fn.filereadable(defaults_path) ~= 1 then return {} end
  local ok, raw = pcall(vim.fn.readfile, defaults_path)
  if not ok or #raw == 0 then return {} end
  local decoded_ok, data = pcall(vim.json.decode, table.concat(raw, "\n"))
  return (decoded_ok and type(data) == "table") and data or {}
end

local function save_provider_default(provider_name, field, value)
  if not provider_name or not value or value == "" then return end
  local data = load_saved_defaults()
  data[provider_name] = data[provider_name] or {}
  if data[provider_name][field] == value then return end
  data[provider_name][field] = value
  vim.fn.mkdir(vim.fn.fnamemodify(defaults_path, ":h"), "p")
  pcall(vim.fn.writefile, { vim.json.encode(data) }, defaults_path)
end

local function find_session_by_config_options(config_options)
  local ok, registry = pcall(require, "agentic.session_registry")
  if not ok then return nil end
  for _, session in ipairs(registry.list()) do
    if session.config_options == config_options then return session end
  end
  return nil
end

local function update_live_provider_default(config_options, field, value)
  local session = find_session_by_config_options(config_options)
  if not session or not session.provider_name then return end
  local cfg = require("agentic.config").acp_providers[session.provider_name]
  if cfg then cfg[field] = value end
  if session.agent and session.agent.provider_config then session.agent.provider_config[field] = value end
  save_provider_default(session.provider_name, field, value)
end

local status_display = {
  running = "󰔛 运行中",
  permission = "󰂞 待审批",
  done = "✔ 已完成",
  error = "✖ 出错",
  idle = "· 空闲",
}

local function get_session_meta(session_key)
  local ok, registry = pcall(require, "agentic.session_registry")
  if not ok then return "Untitled", "Agent" end
  local session = registry.get(session_key)
  local title = session and session.chat_history and session.chat_history.title or ""
  local provider = session
      and session.agent
      and session.agent.provider_config
      and session.agent.provider_config.name
    or "Agent"
  return title ~= "" and title or "Untitled", provider
end

local function set_chat_markdown_render(session_key, enabled)
  local ok_reg, registry = pcall(require, "agentic.session_registry")
  if not ok_reg then return end
  local session = registry.get(session_key)
  local chat_buf = session and session.widget and session.widget.buf_nrs and session.widget.buf_nrs.chat
  if not chat_buf or not vim.api.nvim_buf_is_valid(chat_buf) then return end

  if enabled then
    pcall(vim.treesitter.start, chat_buf, "markdown")
  elseif vim.api.nvim_buf_line_count(chat_buf) > 5000 then
    -- 超长对话流式写入时一并暂停 Treesitter，避免频繁增量重解析卡顿
    pcall(vim.treesitter.stop, chat_buf)
  end

  local ok_mgr, manager = pcall(require, "render-markdown.core.manager")
  if ok_mgr then pcall(manager.set_buf, chat_buf, enabled) end
end

local function toggle_markdown_render()
  local buf = vim.api.nvim_get_current_buf()
  local ft = vim.bo[buf].filetype
  if ft == "AgenticChat" or ft == "markdown" then
    pcall(vim.treesitter.start, buf, "markdown")
  end
  require("render-markdown").buf_toggle()
end

local function is_session_visible_here(session_key)
  local ok, registry = pcall(require, "agentic.session_registry")
  if not ok then return false end
  local session = registry.get(session_key)
  return session ~= nil and session.widget:get_visible_tab_id() == vim.api.nvim_get_current_tabpage()
end

local function notify_session(session_key, message, level)
  local title, provider = get_session_meta(session_key)
  vim.notify(("󱚠 #%d [%s] %s：%s"):format(session_key, provider, title, message), level, { title = provider })
end

local function scroll_agentic_chat(key)
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local buf = vim.api.nvim_win_get_buf(win)
    if vim.bo[buf].filetype == "AgenticChat" then
      local termcodes = vim.api.nvim_replace_termcodes(key, true, false, true)
      vim.api.nvim_win_call(win, function() vim.cmd.normal { args = { termcodes }, bang = true } end)
      return
    end
  end
end

local function setup_input_chat_scroll()
  local group = vim.api.nvim_create_augroup("AgenticInputChatScroll", { clear = true })
  vim.api.nvim_create_autocmd("FileType", {
    group = group,
    pattern = "AgenticInput",
    callback = function(args)
      local map = function(lhs, key, desc)
        vim.keymap.set({ "i", "n" }, lhs, function() scroll_agentic_chat(key) end, {
          buffer = args.buf,
          silent = true,
          desc = desc,
        })
      end
      map("<A-j>", "<C-e>", "Scroll Agentic chat down 1 line")
      map("<A-k>", "<C-y>", "Scroll Agentic chat up 1 line")
      map("<A-d>", "<C-d>", "Scroll Agentic chat down half page")
      map("<A-u>", "<C-u>", "Scroll Agentic chat up half page")
    end,
  })
end

local function user_heading_target_row(bufnr, direction, count, cursor_row)
  if count < 1 or not vim.api.nvim_buf_is_valid(bufnr) then return nil end
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local rows = {}
  for idx, line in ipairs(lines) do
    if line:match "^## .*User$" then rows[#rows + 1] = idx - 1 end
  end

  local seen = 0
  if direction > 0 then
    for _, row in ipairs(rows) do
      if row > cursor_row then
        seen = seen + 1
        if seen == count then return row end
      end
    end
  else
    for i = #rows, 1, -1 do
      if rows[i] < cursor_row then
        seen = seen + 1
        if seen == count then return rows[i] end
      end
    end
  end
  return nil
end

local function open_current_session_in_tui()
  local ok, registry = pcall(require, "agentic.session_registry")
  if not ok then return end
  local session = registry.current()
  if not session or not session.session_id or session.session_id == "" then
    vim.notify("当前没有可交接的活跃会话", vim.log.levels.WARN, { title = "Agentic" })
    return
  end

  local cmd
  if session.provider_name == "agy-acp" then
    cmd = { "agy", "--settings", '{"altScreenMode":"always"}', "-r", session.session_id }
  elseif session.provider_name == "codex-acp" then
    cmd = { "codex", "resume", session.session_id }
  else
    vim.notify("该 Provider 暂不支持终端 TUI 交接", vim.log.levels.WARN, { title = "Agentic" })
    return
  end

  require("snacks").terminal.toggle(cmd, {
    interactive = true,
    win = {
      position = "float",
      width = 0.85,
      height = 0.85,
      border = "rounded",
      keys = {
        q = "hide",
      },
    },
  })
end

local function quit_agentic()
  local ok_reg, registry = pcall(require, "agentic.session_registry")
  if ok_reg then
    for _, session in ipairs(registry.list()) do
      pcall(registry.destroy, session.session_key)
    end
  end
  for key in pairs(session_status) do
    session_status[key] = nil
  end
  local ok_inst, instance = pcall(require, "agentic.acp.agent_instance")
  if ok_inst then pcall(instance.cleanup_all, instance) end
  vim.notify("已退出全部 Agent 会话并结束后台进程", vim.log.levels.INFO, { title = "Agentic" })
end

local function select_session_with_status()
  local registry = require "agentic.session_registry"
  local sessions = registry.list()
  if #sessions == 0 then
    vim.notify("当前没有活跃的 Agent 会话", vim.log.levels.INFO, { title = "Agentic" })
    return
  end

  table.sort(sessions, function(a, b) return a.session_key < b.session_key end)

  -- 清理已销毁会话的残留状态
  local alive = {}
  for _, s in ipairs(sessions) do
    alive[s.session_key] = true
  end
  for key in pairs(session_status) do
    if not alive[key] then session_status[key] = nil end
  end

  local current_tab = vim.api.nvim_get_current_tabpage()
  vim.ui.select(sessions, {
    prompt = "Agent 会话：",
    format_item = function(item)
      local visible = item.widget:get_visible_tab_id() == current_tab and "● " or "  "
      local state = status_display[session_status[item.session_key] or "idle"]
      local title = item.chat_history and item.chat_history.title or ""
      if title == "" then title = "Untitled" end
      local provider = item.agent and item.agent.provider_config and item.agent.provider_config.name or "Agent"
      return ("%s[%s]  %s [%s] (#%d)"):format(visible, state, title, provider, item.session_key)
    end,
  }, function(selected)
    if selected and selected.session_key then registry.show_session(selected.session_key) end
  end)
end

---@type LazySpec
return {
  "carlos-algms/agentic.nvim",
  opts = {
    provider = "agy-acp",
    acp_providers = {
      ["agy-acp"] = {
        name = "Antigravity",
        command = "agy",
        args = { "acp" },
      },
      ["codex-acp"] = {
        name = "Codex",
        command = "codex-acp",
      },
    },
    provider_switcher = {
      hide_unhealthy_providers = true,
    },
    windows = {
      position = "right",
      width = "45%",
      chat = {
        win_opts = {
          signcolumn = "yes:1",
          foldcolumn = "0",
          cursorline = false,
        },
      },
      input = {
        height = 6,
        win_opts = {
          signcolumn = "yes:1",
          cursorline = false,
        },
      },
    },
    headers = {
      chat = function(parts)
        local title = parts.title or "Agent"
        if parts.suffix and parts.suffix ~= "" then
          return (" 󱚠 %s · %s "):format(title, parts.suffix)
        end
        return (" 󱚠 %s "):format(title)
      end,
      input = { title = " 󰍡 Prompt ", suffix = "<C-s> 发送 · <S-Tab> 模式" },
      code = { title = " 󰅩 Code " },
      files = { title = " 󰈙 Files " },
      diagnostics = { title = " 󰒡 Diagnostics " },
      todos = { title = " 󰄲 Todos " },
    },
    chat_icons = {
      user = "󰀄 ",
      agent = "󱚠 ",
    },
    message_icons = {
      thinking = "󰧑",
      finished = "󰄬",
      stopped = "󰓛",
      error = "󰅚",
    },
    diagnostic_icons = {
      error = "",
      warn = "",
      info = "",
      hint = "",
    },
    spinner_chars = {
      generating = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" },
      thinking = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" },
      searching = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" },
    },
    keymaps = {
      prompt = {
        paste_image = {
          { "<localLeader>i", mode = { "n" } },
          { "<C-v>", mode = { "i" } },
        },
      },
    },
    hooks = {
      on_prompt_submit = function(data)
        session_status[data.session_key] = "running"
        -- 流式输出期间暂停 render-markdown，避免与高频 G0zb 叠加导致 decor_conceal_line 满载
        set_chat_markdown_render(data.session_key, false)
      end,
      on_request_permission = function(data)
        session_status[data.session_key] = "permission"
        if not is_session_visible_here(data.session_key) then
          notify_session(data.session_key, "等待权限审批", vim.log.levels.WARN)
        end
      end,
      on_response_complete = function(data)
        session_status[data.session_key] = data.success and "done" or "error"
        -- 本轮生成结束后恢复 Markdown 美化渲染
        set_chat_markdown_render(data.session_key, true)
        if not data.success then
          notify_session(data.session_key, "执行出错", vim.log.levels.ERROR)
        elseif not is_session_visible_here(data.session_key) then
          notify_session(data.session_key, "已完成", vim.log.levels.INFO)
        end
      end,
    },
  },
  config = function(_, opts)
    -- 启动时按 Provider 恢复上次主动选择的默认模型和思考深度（仅作用于新建会话，不影响 `,r` 恢复历史会话）
    local saved = load_saved_defaults()
    for provider, prefs in pairs(saved) do
      if opts.acp_providers and opts.acp_providers[provider] then
        if prefs.initial_model then opts.acp_providers[provider].initial_model = prefs.initial_model end
        if prefs.default_thought_level then
          opts.acp_providers[provider].default_thought_level = prefs.default_thought_level
        end
      end
    end

    local agentic = require "agentic"
    agentic.setup(opts)
    agentic.select_session = select_session_with_status
    -- 新建或恢复会话时默认保留当前会话在后台，不再弹出二次确认（需销毁时用 `,D`）
    require("agentic.session_registry").choose_session_lifecycle = function(_, _, on_selected) on_selected(false) end
    -- `]]` / `[[` 仅按 User 消息跳转，跳过 Agent 回复中的普通标题
    require("agentic.ui.chat_navigation").heading_target_row = user_heading_target_row
    setup_input_chat_scroll()
    vim.api.nvim_create_user_command("AgenticQuit", quit_agentic, { desc = "Destroy all Agentic sessions and stop ACP processes" })

    -- 每次主动切换模型 / 思考深度时，同步更新内存配置并持久化，供下次新建会话沿用
    local AgentConfigOptions = require "agentic.acp.agent_config_options"
    local orig_model_change = AgentConfigOptions.handle_model_change
    AgentConfigOptions.handle_model_change = function(self, model_id, is_legacy, on_done)
      update_live_provider_default(self, "initial_model", model_id)
      return orig_model_change(self, model_id, is_legacy, on_done)
    end
    local orig_thought_change = AgentConfigOptions.handle_thought_level_change
    AgentConfigOptions.handle_thought_level_change = function(self, value)
      update_live_provider_default(self, "default_thought_level", value)
      return orig_thought_change(self, value)
    end
  end,
  keys = {
    { "<LocalLeader>", nil, desc = "Antigravity" },
    {
      "<LocalLeader>c",
      function() require("agentic").toggle() end,
      mode = { "n", "v" },
      desc = "Toggle Antigravity chat",
    },
    {
      "<LocalLeader>a",
      function() require("agentic").add_selection_or_file_to_context() end,
      mode = { "n", "v" },
      desc = "Add file or selection to Antigravity",
    },
    {
      "<LocalLeader>n",
      function() require("agentic").new_session() end,
      mode = { "n", "v" },
      desc = "New Agent session",
    },
    {
      "<LocalLeader>N",
      function() require("agentic").new_session_with_provider() end,
      mode = { "n", "v" },
      desc = "New session (pick provider: Antigravity / Codex)",
    },
    {
      "<LocalLeader>r",
      function() require("agentic").restore_session() end,
      desc = "Restore Antigravity session",
    },
    {
      "<LocalLeader>l",
      function() require("agentic").select_session() end,
      desc = "Select live Agent session (with status)",
    },
    {
      "<LocalLeader>T",
      open_current_session_in_tui,
      desc = "Open current session in TUI (sidecar / fork / rewind)",
    },
    {
      "<LocalLeader>x",
      function() require("agentic").stop_generation() end,
      mode = { "n", "v" },
      desc = "Stop current Agent generation",
    },
    {
      "<LocalLeader>M",
      toggle_markdown_render,
      desc = "Toggle Markdown rendering in current buffer",
    },
    {
      "<LocalLeader>Q",
      quit_agentic,
      desc = "Quit Agentic (destroy all sessions & stop ACP processes)",
    },
  },
}
