local source_path = debug.getinfo(1, "S").source:sub(2)
local project_directory = vim.fn.fnamemodify(source_path, ":p:h:h")
vim.opt.runtimepath:append(project_directory)

local noxe = require "commands.noxe"
local temporary_directory = vim.fn.tempname()
local diary_directory = temporary_directory .. "/Diary"
local notifications = {}
local original_notify = vim.notify

local function assert_equal(actual, expected, description)
  if actual ~= expected then error(('%s\nexpected: %s\nactual: %s'):format(description, expected, actual)) end
end

local function assert_truthy(value, description)
  if not value then error(description) end
end

local function real_path(path)
  return vim.uv.fs_realpath(path) or path
end

local function assert_notification(expected_fragment, description)
  for _, notification in ipairs(notifications) do
    if notification:find(expected_fragment, 1, true) then return end
  end
  error(description)
end

local function reset_notifications()
  notifications = {}
end

local function set_modification_time(path, seconds)
  local success, error_message = vim.uv.fs_utime(path, seconds, seconds)
  assert_truthy(success, "failed to set modification time: " .. (error_message or "unknown"))
end

vim.notify = function(message) table.insert(notifications, message) end
vim.fn.mkdir(diary_directory, "p")
vim.env.NOXE_DIARY_DIR = diary_directory
vim.env.NOXE_AUTHOR = "test author"

local created_path = noxe.create "created from nvim"
assert_truthy(created_path, "Noxe creates a diary with an explicit topic")
assert_equal(real_path(vim.api.nvim_buf_get_name(0)), real_path(created_path), "Noxe opens the created diary in the current window")
local created_lines = vim.fn.readfile(created_path)
assert_equal(created_lines[1], "---", "created diary has front matter")
assert_equal(created_lines[3], 'author: "test author"', "created diary writes the configured author")

reset_notifications()
noxe.create "created from nvim"
assert_notification("diary already exists", "Noxe does not overwrite an existing diary")

reset_notifications()
noxe.create "invalid/topic"
assert_notification("topic must not contain", "Noxe rejects path separators in topics")

reset_notifications()
local original_git_config_global = vim.env.GIT_CONFIG_GLOBAL
local original_git_config_nosystem = vim.env.GIT_CONFIG_NOSYSTEM
vim.env.NOXE_AUTHOR = nil
vim.env.GIT_CONFIG_GLOBAL = "/dev/null"
vim.env.GIT_CONFIG_NOSYSTEM = "1"
noxe.create "missing author"
assert_notification("author is empty", "Noxe rejects creation without an author")
vim.env.NOXE_AUTHOR = "test author"
vim.env.GIT_CONFIG_GLOBAL = original_git_config_global
vim.env.GIT_CONFIG_NOSYSTEM = original_git_config_nosystem

reset_notifications()
local original_input = vim.ui.input
vim.ui.input = function(_, callback) callback(nil) end
noxe.prompt_for_topic()
vim.ui.input = original_input
assert_notification("diary creation cancelled", "Noxe reports a cancelled topic prompt")

local older_path = diary_directory .. "/older.md"
local newer_path = diary_directory .. "/newer.md"
local base_time = os.time() + 10
vim.fn.writefile({}, older_path)
vim.fn.writefile({}, newer_path)
set_modification_time(older_path, base_time)
set_modification_time(newer_path, base_time + 1)
assert_equal(noxe.find_latest_diary(), newer_path, "NoxeEdit selects the most recently modified diary")

local tie_a_path = diary_directory .. "/a.md"
local tie_z_path = diary_directory .. "/z.md"
vim.fn.writefile({}, tie_a_path)
vim.fn.writefile({}, tie_z_path)
set_modification_time(tie_a_path, base_time + 2)
set_modification_time(tie_z_path, base_time + 2)
assert_equal(noxe.edit_latest(), tie_z_path, "NoxeEdit resolves equal modification times by file name")
assert_equal(real_path(vim.api.nvim_buf_get_name(0)), real_path(tie_z_path), "NoxeEdit opens the latest diary in the current window")

vim.fn.delete(diary_directory, "rf")
vim.fn.mkdir(diary_directory, "p")
reset_notifications()
noxe.edit_latest()
assert_notification("no Markdown diaries found", "NoxeEdit rejects an empty diary directory")

vim.fn.delete(diary_directory, "rf")
reset_notifications()
noxe.edit_latest()
assert_notification("diary directory does not exist", "NoxeEdit rejects a missing diary directory")

vim.notify = original_notify
vim.env.NOXE_DIARY_DIR = nil
vim.env.NOXE_AUTHOR = nil
vim.fn.delete(temporary_directory, "rf")
print "PASS: Neovim noxe behavior"
