vim.opt.runtimepath:prepend(vim.fn.getcwd())

local api = require("code-review")
local diff = require("code-review.diff")
local sidebar = require("code-review.sidebar")
local state = require("code-review.state")
local workspace = require("code-review.workspace")

local function assert_eq(actual, expected, message)
  if actual ~= expected then
    error(
      string.format(
        "%s: expected %s, got %s",
        message or "assertion failed",
        vim.inspect(expected),
        vim.inspect(actual)
      ),
      2
    )
  end
end

local function assert_truthy(value, message)
  if not value then
    error(message or "expected truthy value", 2)
  end
end

local function assert_match(value, pattern, message)
  if not tostring(value):match(pattern) then
    error(
      string.format(
        "%s: expected %s to match %s",
        message or "assertion failed",
        vim.inspect(value),
        vim.inspect(pattern)
      ),
      2
    )
  end
end

local function run(cwd, args)
  local result = vim.system(args, { cwd = cwd, text = true }):wait()
  if result.code ~= 0 then
    error(table.concat(args, " ") .. " failed: " .. (result.stderr or result.stdout or ""), 2)
  end
  return result.stdout
end

local function write(path, lines)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  vim.fn.writefile(lines, path)
end

local notifications = {}
vim.notify = function(message, level, opts)
  table.insert(notifications, { message = message, level = level, opts = opts })
end

api.setup({ storage = { dir = vim.fn.tempname() }, sidebar = { width = 24 } })
assert_eq(vim.fn.exists(":CodeReview"), 2, "CodeReview command registered")
assert_eq(vim.fn.exists(":CodeReviewOpen"), 0, "CodeReviewOpen command not registered")
assert_eq(vim.fn.exists(":CodeReviewRefresh"), 0, "CodeReviewRefresh command not registered")

local available, availability = diff.is_available()
if vim.fn.exists(":CodeDiff") ~= 2 then
  assert_eq(available, false, "CodeDiff missing in test environment")
  assert_match(availability, "CodeDiff is not available", "missing CodeDiff message")
end

local missing_session = {
  repo = { root = vim.fn.getcwd() },
  files = { ["README.md"] = { path = "README.md", status = "modified" } },
}
state.set_session(missing_session)
local selected, missing_err = workspace.select_file("README.md")
assert_eq(selected, "README.md", "workspace keeps selected file when CodeDiff is missing")
assert_eq(state.current_file, "README.md", "current file survives missing CodeDiff")
if vim.fn.exists(":CodeDiff") ~= 2 then
  assert_match(missing_err, "CodeDiff", "select_file surfaces CodeDiff error")
end

local unborn = vim.fn.tempname()
vim.fn.mkdir(unborn, "p")
run(unborn, { "git", "init" })
write(unborn .. "/new.lua", { "return true" })
run(unborn, { "git", "add", "new.lua" })
local unborn_session = {
  repo = { root = unborn },
  target = { kind = "working_tree" },
  files = { ["new.lua"] = { path = "new.lua", status = "added" } },
}
state.set_session(unborn_session)
local unborn_opened, unborn_err = diff.open_explorer(unborn_session)
assert_eq(unborn_opened, nil, "unborn repo does not open CodeDiff explorer")
assert_match(unborn_err, "initial commit", "unborn repo error is clear")

local repo = vim.fn.tempname()
vim.fn.mkdir(repo, "p")
run(repo, { "git", "init" })
run(repo, { "git", "checkout", "-B", "main" })
run(repo, { "git", "config", "user.email", "phase5@example.invalid" })
run(repo, { "git", "config", "user.name", "Phase 5" })
write(repo .. "/a.lua", { "return 1" })
write(repo .. "/b.lua", { "return 1" })
run(repo, { "git", "add", "." })
run(repo, { "git", "commit", "-m", "initial" })
write(repo .. "/a.lua", { "return 2" })
write(repo .. "/b.lua", { "return 2" })

local code_diff_calls = {}
vim.api.nvim_create_user_command("CodeDiff", function()
  table.insert(code_diff_calls, vim.api.nvim_buf_get_name(0))
  vim.cmd("rightbelow split")
end, { force = true })

local previous_cwd = vim.fn.getcwd()
vim.cmd("cd " .. vim.fn.fnameescape(repo))
vim.cmd("CodeReview")
vim.cmd("cd " .. vim.fn.fnameescape(previous_cwd))
assert_truthy(state.session.files["a.lua"], "bare CodeReview discovers a.lua")
assert_truthy(state.session.files["b.lua"], "bare CodeReview discovers b.lua")
assert_eq(#code_diff_calls, 1, "bare CodeReview invokes CodeDiff explorer")
api.close()
code_diff_calls = {}

local opened = assert(api.open({ kind = "working_tree", cwd = repo }))
assert_eq(sidebar.is_open() and true or false, false, "api.open does not open custom sidebar")
assert_eq(#code_diff_calls, 1, "api.open invokes CodeDiff explorer")
assert_truthy(opened.session.files["a.lua"], "a.lua discovered")
assert_truthy(opened.session.files["b.lua"], "b.lua discovered")

local first = assert(workspace.select_file("a.lua"))
assert_eq(first, "a.lua", "select_file returns selected file")
assert_eq(#code_diff_calls, 2, "select_file invokes :CodeDiff")
assert_match(code_diff_calls[2], "a%.lua$", "CodeDiff invoked from selected file buffer")
assert_truthy(
  state.windows.diff and vim.api.nvim_win_is_valid(state.windows.diff),
  "diff window tracked"
)

vim.api.nvim_win_set_cursor(state.windows.diff, { 1, 0 })
local anchor = assert(diff.get_cursor_anchor())
assert_eq(anchor.file, "a.lua", "anchor file")
assert_truthy(anchor.side == "new" or anchor.side == "old", "anchor side is best effort")
assert_eq(anchor.line, 1, "anchor line")
assert_eq(anchor.approximate, true, "anchor marked approximate")
assert_eq(anchor.supported, false, "anchor exact metadata unsupported")

local second = assert(workspace.select_file("b.lua"))
assert_eq(second, "b.lua", "can switch selected files")
assert_eq(state.current_file, "b.lua", "current file changes")
assert_eq(#code_diff_calls, 3, "switching files invokes :CodeDiff again")
assert_match(code_diff_calls[3], "b%.lua$", "CodeDiff invoked for second file")

assert(workspace.refresh())
assert_eq(sidebar.is_open() and true or false, false, "refresh does not open custom sidebar")
assert_truthy(#code_diff_calls >= 4, "refresh reopens CodeDiff explorer")

assert(diff.close() or true, "diff.close does not crash")
api.close()

print("phase5 diff checks passed")
