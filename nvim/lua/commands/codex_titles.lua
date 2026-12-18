local M = {}

-- Codex emits the thread name as the terminal title, or its UUID until named.
M.title_config = 'tui.terminal_title=["thread"]'
local uuid = "^" .. string.rep("%x", 8) .. string.rep("%-%x%x%x%x", 3) .. "%-" .. string.rep("%x", 12) .. "$"

local function label(value)
  if type(value) ~= "string" then return end
  local text = vim.trim(value:gsub("%c", " "):gsub("%s+", " "))
  if text == "" then return end
  if vim.fn.strchars(text) > 48 then return vim.fn.strcharpart(text, 0, 47) .. "…" end
  return text
end

local function database()
  local home = vim.env.CODEX_SQLITE_HOME or vim.env.CODEX_HOME or vim.fn.expand "~/.codex"
  local latest, version = nil, -1
  for name in vim.fs.dir(home) do
    local candidate = tonumber(name:match "^state_(%d+)%.sqlite$")
    if candidate and candidate > version then
      latest, version = name, candidate
    end
  end
  if latest then return vim.fs.joinpath(home, latest) end
end

local function saved_titles(ids)
  if #ids == 0 or vim.fn.executable "sqlite3" == 0 then return {} end
  local path = database()
  if not path then return {} end
  -- Only UUIDs validated below reach this query. Never match by cwd or recency.
  local sql = [[
    SELECT id, substr(name, 1, 256) AS name, substr(title, 1, 256) AS title,
           substr(first_user_message, 1, 256) AS first_message, substr(preview, 1, 256) AS preview
    FROM threads WHERE id IN (']] .. table.concat(ids, "','") .. "')"
  local result = vim
    .system({ "sqlite3", "-init", "/dev/null", "-readonly", "-json", path, sql }, { text = true })
    :wait(200)
  if result.code ~= 0 or not result.stdout or result.stdout == "" then return {} end
  local ok, rows = pcall(vim.json.decode, result.stdout)
  if not ok then return {} end
  local titles = {}
  for _, row in ipairs(rows) do
    titles[row.id] = label(row.name) or label(row.title) or label(row.first_message) or label(row.preview)
  end
  return titles
end

function M.for_sessions(states)
  local titles, pending, ids = {}, {}, {}
  for _, state in ipairs(states) do
    local buf = state.terminal.buf
    if buf and vim.api.nvim_buf_is_valid(buf) and vim.tbl_contains(state.tool.cmd, M.title_config) then
      local title = vim.b[buf].term_title
      if type(title) == "string" and not vim.startswith(title, "term://") then
        if title:match(uuid) then
          pending[state.session.id] = title
          ids[#ids + 1] = title
        else
          titles[state.session.id] = label(title)
        end
      end
    end
  end
  local saved = saved_titles(ids)
  for id, thread in pairs(pending) do
    titles[id] = saved[thread]
  end
  return titles
end

return M
