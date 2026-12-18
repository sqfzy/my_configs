local M = {}

local active_id
local next_slot = 1

local function sessions()
  local states = require("sidekick.cli.state").get { attached = true, terminal = true }
  local result = vim.tbl_filter(
    function(state) return state.tool.name == "codex" or state.tool.name:match "^codex_%d+$" end,
    states
  )
  table.sort(result, function(a, b)
    local a_slot = tonumber(a.tool.name:match "_(%d+)$") or 0
    local b_slot = tonumber(b.tool.name:match "_(%d+)$") or 0
    if a_slot ~= b_slot then return a_slot < b_slot end
    return a.session.cwd < b.session.cwd
  end)
  return result
end

local function find(id)
  for _, state in ipairs(sessions()) do
    if state.session.id == id then return state end
  end
end

local function hide_others(id)
  for _, other in ipairs(sessions()) do
    if other.session.id ~= id then other.terminal:hide() end
  end
end

local function activate(state)
  hide_others(state.session.id)
  active_id = state.session.id
end

function M.current()
  local states = sessions()
  local buffer = vim.api.nvim_get_current_buf()
  for _, state in ipairs(states) do
    if state.terminal.buf == buffer then
      active_id = state.session.id
      return state
    end
  end
  for _, state in ipairs(states) do
    if state.session.id == active_id then return state end
  end
  local cwd = require("sidekick.cli.session").cwd()
  local state
  for _, candidate in ipairs(states) do
    if candidate.session.cwd == cwd then
      state = candidate
      break
    end
  end
  state = state or states[1]
  active_id = state and state.session.id or nil
  return state
end

function M.new(opts)
  local config = require "sidekick.config"
  local tools = config.cli.tools
  while tools["codex_" .. next_slot] do
    next_slot = next_slot + 1
  end
  local name = "codex_" .. next_slot
  next_slot = next_slot + 1
  tools[name] = vim.deepcopy(config.get_tool("codex").config)
  -- Each slot is its own local terminal, without external process discovery.
  tools[name].is_proc = nil
  require("sidekick.cli.session").setup()
  hide_others()
  local state = require("sidekick.cli.state").attach({ tool = config.get_tool(name) }, { focus = false })
  if not state.terminal or not state.terminal:is_running() then
    vim.notify("无法启动 Codex 会话：" .. name, vim.log.levels.ERROR)
    return
  end
  activate(state)
  state.terminal:show()
  if not opts or opts.focus ~= false then state.terminal:focus() end
  return state
end

function M.select()
  local states = sessions()
  if #states == 0 then return M.new() end
  local current = M.current()
  local titles = require("commands.codex_titles").for_sessions(states)
  vim.ui.select(states, {
    prompt = "Codex 会话",
    kind = "codex_sessions",
    format_item = function(state)
      local marker = current and current.session.id == state.session.id and "● " or "  "
      local title = titles[state.session.id] or "新会话"
      return marker .. title .. "  [" .. state.tool.name .. "]  " .. vim.fn.fnamemodify(state.session.cwd, ":~")
    end,
  }, function(choice)
    if not choice then return end
    local state = find(choice.session.id)
    if not state then
      vim.notify("该 Codex 会话已结束", vim.log.levels.WARN)
      return
    end
    activate(state)
    require("sidekick.cli").show { filter = { session = state.session.id } }
  end)
end

function M.toggle()
  local state = M.current()
  if not state then return M.new() end
  activate(state)
  require("sidekick.cli").toggle { filter = { session = state.session.id }, focus = true }
end

function M.focus()
  local state = M.current()
  if not state then return M.new() end
  activate(state)
  require("sidekick.cli").focus { filter = { session = state.session.id } }
end

function M.send(opts, target_id)
  local cli = require "sidekick.cli"
  opts = vim.deepcopy(opts or {})
  -- Capture editor/selection context before creating or focusing a terminal.
  if not opts.text then
    local _, rendered = cli.render(opts)
    if not rendered or #rendered == 0 then return end
    opts.text = rendered
  end
  local state
  if target_id then
    state = find(target_id)
  else
    state = M.current()
  end
  if target_id and not state then
    vim.notify("目标 Codex 会话已结束，未发送内容", vim.log.levels.WARN)
    return
  end
  state = state or M.new { focus = false }
  if not state then return end
  activate(state)
  opts.name = nil
  opts.filter = { session = state.session.id }
  opts.submit = false
  cli.send(opts)
end

function M.setup()
  local group = vim.api.nvim_create_augroup("CodexActiveSession", { clear = true })
  vim.api.nvim_create_autocmd({ "WinEnter", "BufEnter" }, {
    group = group,
    callback = function()
      if vim.bo.filetype == "sidekick_terminal" then M.current() end
    end,
  })
end

return M
