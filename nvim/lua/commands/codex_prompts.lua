local M = {}

local prompt_directory = "/Users/sqfzy/work_space/my_notes/Work/prompt"

function M.select(directory)
  directory = directory or prompt_directory
  local context = require("sidekick.cli.context").get()
  local items = {}

  local function add(name, body)
    items[#items + 1] = {
      text = name,
      preview = { text = body, ft = "markdown" },
    }
  end

  if vim.fn.isdirectory(directory) == 1 then
    local files = vim.fn.globpath(directory, "**/*", false, true)
    table.sort(files)
    for _, path in ipairs(files) do
      local extension = vim.fn.fnamemodify(path, ":e"):lower()
      if (extension == "md" or extension == "txt") and vim.fn.filereadable(path) == 1 then
        local ok, lines = pcall(vim.fn.readfile, path, "b")
        if ok then
          local body = table.concat(lines, "\n")
          if vim.trim(body) ~= "" then
            local name = (vim.fs.relpath(directory, path) or vim.fn.fnamemodify(path, ":t")):gsub("%.[^.]+$", "")
            -- File contents are literal text, not Sidekick templates: preserve braces and code blocks.
            add("Work / " .. name, body)
          end
        else
          vim.notify("无法读取提示词文件：" .. path, vim.log.levels.WARN)
        end
      end
    end
  else
    vim.notify("提示词目录不存在：" .. directory, vim.log.levels.WARN)
  end

  local prompts = require("sidekick.config").cli.prompts
  local names = vim.tbl_keys(prompts)
  table.sort(names)
  for _, name in ipairs(names) do
    local body, rendered = context:render { prompt = name }
    if rendered and #rendered > 0 then add("内置 / " .. name, body) end
  end

  return require("snacks").picker.select(items, {
    prompt = "Codex 提示词",
    kind = "codex_prompts",
    format_item = function(item) return item.text end,
    snacks = {
      format = function(item) return { { item.text } } end,
      preview = "preview",
      layout = { preset = "vscode", hidden = {} },
    },
  }, function(item)
    if item then
      vim.fn.setreg("+", item.preview.text, "v")
      vim.notify "提示词已复制到剪贴板"
    end
  end)
end

return M
