local uv = vim.uv

local M = {}

local function notify_error(message)
  vim.notify(message, vim.log.levels.ERROR)
end

local function diary_directory()
  local configured_directory = vim.env.NOXE_DIARY_DIR
  if configured_directory and configured_directory ~= "" then return vim.fn.expand(configured_directory) end

  return vim.fn.expand "~/work_space/my_notes/Diary"
end

local function validate_diary_directory(path, writable)
  if vim.fn.isdirectory(path) ~= 1 then
    notify_error("diary directory does not exist diary_directory=" .. path)
    return false
  end

  if writable and vim.fn.filewritable(path) ~= 2 then
    notify_error("diary directory is not writable diary_directory=" .. path)
    return false
  end

  return true
end

local function validate_topic(topic)
  if topic == "" then return nil, "topic must not be empty" end
  if topic:find "[%z\1-\31\127/]" then return nil, "topic must not contain control characters or /" end

  return topic
end

local function diary_author(path)
  local configured_author = vim.env.NOXE_AUTHOR
  if configured_author and configured_author ~= "" then return configured_author end

  local result = vim.system({ "git", "-C", path, "config", "user.name" }, { text = true }):wait()
  local author = result.code == 0 and vim.trim(result.stdout) or ""
  if author == "" then return nil, "author is empty; set NOXE_AUTHOR or git config user.name" end

  return author
end

local function escape_yaml_string(value)
  local escaped_value = value:gsub("\\", "\\\\")
  return (escaped_value:gsub('"', '\\"'))
end

local function diary_content(title, author, timestamp)
  return table.concat({
    "---",
    ('title: "%s"'):format(escape_yaml_string(title)),
    ('author: "%s"'):format(escape_yaml_string(author)),
    ('date: "%s"'):format(timestamp),
    "---",
    "",
  }, "\n")
end

local function create_diary_file(path, content)
  local file_descriptor, open_error = uv.fs_open(path, "wx", 420)
  if not file_descriptor then return nil, open_error end

  local written_bytes, write_error = uv.fs_write(file_descriptor, content, -1)
  uv.fs_close(file_descriptor)
  if written_bytes == #content then return true end

  uv.fs_unlink(path)
  return nil, write_error or "incomplete write"
end

local function open_diary(path)
  vim.cmd.edit(vim.fn.fnameescape(path))
end

function M.create(topic)
  local diary_path = diary_directory()
  if not validate_diary_directory(diary_path, true) then return end

  local validated_topic, topic_error = validate_topic(topic)
  if not validated_topic then
    notify_error(topic_error)
    return
  end

  local author, author_error = diary_author(diary_path)
  if not author then
    notify_error(author_error)
    return
  end

  local date_prefix = os.date "%Y-%m-%d"
  local timestamp = os.date "%Y-%m-%d %H:%M:%S"
  local title = date_prefix .. " " .. validated_topic
  local file_path = vim.fs.joinpath(diary_path, title .. ".md")
  local created, create_error = create_diary_file(file_path, diary_content(title, author, timestamp))
  if not created then
    local message = uv.fs_stat(file_path) and "diary already exists" or "failed to create diary"
    notify_error(('%s diary_path=%s error=%s'):format(message, file_path, create_error or "unknown"))
    return
  end

  vim.notify("created diary diary_path=" .. file_path, vim.log.levels.INFO)
  local opened, open_error = pcall(open_diary, file_path)
  if not opened then
    notify_error(("failed to open created diary diary_path=%s error=%s"):format(file_path, open_error))
    return
  end

  return file_path
end

function M.prompt_for_topic()
  vim.ui.input({ prompt = "Diary topic: " }, function(topic)
    if topic == nil then
      vim.notify("diary creation cancelled", vim.log.levels.INFO)
      return
    end

    M.create(vim.trim(topic))
  end)
end

function M.find_latest_diary()
  local diary_path = diary_directory()
  if not validate_diary_directory(diary_path, false) then return end

  vim.notify("scanning diary_directory=" .. diary_path, vim.log.levels.DEBUG)
  local directory_scan, scan_error = uv.fs_scandir(diary_path)
  if not directory_scan then
    notify_error(("failed to scan diary directory diary_directory=%s error=%s"):format(diary_path, scan_error))
    return
  end

  local latest_diary
  while true do
    local name, file_type = uv.fs_scandir_next(directory_scan)
    if not name then break end
    if file_type == "file" and name:sub(-3) == ".md" then
      local file_path = vim.fs.joinpath(diary_path, name)
      local stat, stat_error = uv.fs_stat(file_path)
      if not stat then
        notify_error(("failed to read diary modification time diary_path=%s error=%s"):format(file_path, stat_error))
        return
      end

      local candidate = { path = file_path, modified_at = stat.mtime.sec }
      if not latest_diary or candidate.modified_at > latest_diary.modified_at
        or (candidate.modified_at == latest_diary.modified_at and candidate.path > latest_diary.path) then
        latest_diary = candidate
      end
    end
  end

  if not latest_diary then
    notify_error("no Markdown diaries found diary_directory=" .. diary_path)
    return
  end

  return latest_diary.path
end

function M.edit_latest()
  local file_path = M.find_latest_diary()
  if not file_path then return end

  vim.notify("opening latest_diary_path=" .. file_path, vim.log.levels.INFO)
  local opened, open_error = pcall(open_diary, file_path)
  if not opened then
    notify_error(("failed to open latest diary diary_path=%s error=%s"):format(file_path, open_error))
    return
  end

  return file_path
end

function M.command_create(command)
  local topic = vim.trim(command.args)
  if topic == "" then
    M.prompt_for_topic()
  else
    M.create(topic)
  end
end

return M
