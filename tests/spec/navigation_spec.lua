vim.opt.runtimepath:prepend(vim.fn.getcwd())

local api = require("code-review")
local comments = require("code-review.comments")
local sessions = require("code-review.sessions")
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

local storage = vim.fn.tempname()
api.setup({ storage = { dir = storage }, sidebar = { width = 24 } })

assert_eq(vim.fn.exists(":CodeReview"), 2, "CodeReview command registered")
for _, name in ipairs({
  "CodeReviewOpen",
  "CodeReviewClose",
  "CodeReviewRefresh",
  "CodeReviewNextComment",
  "CodeReviewPrevComment",
  "CodeReviewAddComment",
}) do
  assert_eq(vim.fn.exists(":" .. name), 0, name .. " not registered")
end

local no_session_file, no_session_err = workspace.next_file()
assert_eq(no_session_file, nil, "next file without session returns nil")
assert_match(no_session_err, "no active", "next file without session error")
local no_session_comment, no_session_comment_err = comments.jump(1)
assert_eq(no_session_comment, nil, "next comment without session returns nil")
assert_match(no_session_comment_err, "no active", "next comment without session error")

local repo = vim.fn.tempname()
vim.fn.mkdir(repo, "p")
run(repo, { "git", "init" })
run(repo, { "git", "checkout", "-B", "main" })
run(repo, { "git", "config", "user.email", "navigation@example.invalid" })
run(repo, { "git", "config", "user.name", "Navigation Spec" })
write(repo .. "/a.lua", { "local a = 1", "return a" })
write(repo .. "/b.lua", { "local b = 1", "return b" })
run(repo, { "git", "add", "." })
run(repo, { "git", "commit", "-m", "initial" })
write(repo .. "/a.lua", { "local a = 2", "return a" })
write(repo .. "/b.lua", { "local b = 2", "return b", "" })

local code_diff_calls = {}
vim.api.nvim_create_user_command("CodeDiff", function()
  table.insert(code_diff_calls, vim.api.nvim_buf_get_name(0))
  vim.cmd("rightbelow split")
end, { force = true })

local opened = assert(api.open({ kind = "working_tree", cwd = repo }))
assert_truthy(opened.session.files["a.lua"], "a.lua discovered")
assert_truthy(opened.session.files["b.lua"], "b.lua discovered")

assert_eq(assert(workspace.next_file()), "a.lua", "next file selects first when none selected")
assert_eq(state.current_file, "a.lua", "current file is a.lua")
assert_eq(assert(workspace.next_file()), "b.lua", "next file selects b.lua")
assert_eq(state.current_file, "b.lua", "current file is b.lua")
local last_file, last_err = workspace.next_file()
assert_eq(last_file, nil, "next file stops at last")
assert_match(last_err, "last changed file", "last file boundary error")
assert_eq(state.current_file, "b.lua", "boundary keeps current file")
assert_eq(assert(workspace.prev_file()), "a.lua", "previous file selects a.lua")
local first_file, first_err = workspace.prev_file()
assert_eq(first_file, nil, "previous file stops at first")
assert_match(first_err, "first changed file", "first file boundary error")
assert_eq(state.current_file, "a.lua", "first boundary keeps current file")
assert_truthy(#code_diff_calls >= 3, "file navigation attempts diff opens")

local session = state.session
session.comments = {
  {
    id = "c-b-2",
    type = "issue",
    scope = "line",
    body = "b second",
    anchor = { scope = "line", file = "b.lua", side = "new", line_start = 2, line_end = 2 },
    resolved = false,
  },
  {
    id = "c-a-1",
    type = "note",
    scope = "line",
    body = "a first",
    anchor = { scope = "line", file = "a.lua", side = "new", line_start = 1, line_end = 1 },
    resolved = false,
  },
  {
    id = "c-a-2",
    type = "question",
    scope = "line",
    body = "a second",
    anchor = { scope = "line", file = "a.lua", side = "new", line_start = 2, line_end = 2 },
    resolved = false,
  },
}
assert(sessions.save(session))

state.current_file = "a.lua"
vim.api.nvim_set_current_win(state.windows.diff)
vim.api.nvim_win_set_cursor(0, { 1, 0 })

local next_comment = assert(comments.jump(1))
assert_eq(next_comment.id, "c-a-2", "next comment advances within file")
assert_eq(state.current_file, "a.lua", "next comment keeps a.lua")
assert_eq(vim.api.nvim_win_get_cursor(state.windows.diff)[1], 2, "next comment cursor line")

next_comment = assert(comments.jump(1))
assert_eq(next_comment.id, "c-b-2", "next comment advances by file")
assert_eq(state.current_file, "b.lua", "jump updates current file")
assert_eq(vim.api.nvim_win_get_cursor(state.windows.diff)[1], 2, "jump cursor line")

local past_last, past_last_err = comments.jump(1)
assert_eq(past_last, nil, "next comment stops at last")
assert_match(past_last_err, "last comment", "last comment boundary error")

local previous_comment = assert(comments.jump(-1))
assert_eq(previous_comment.id, "c-a-2", "previous comment returns to a.lua:2")
assert_eq(state.current_file, "a.lua", "previous jump updates current file")

local bad_jump, bad_jump_err =
  require("code-review.diff").jump_to_anchor({ file = "missing.lua", line_start = 1 })
assert_eq(bad_jump, nil, "missing comment file does not jump")
assert_match(bad_jump_err, "not in the active review", "missing comment file error")

local diff_maps = {}
for _, map in ipairs(vim.api.nvim_buf_get_keymap(state.buffers.diff, "n")) do
  diff_maps[map.lhs] = true
end
for _, lhs in ipairs({ "]f", "[f", "]c", "[c", "a", "e", "R", "K", "d" }) do
  assert_eq(diff_maps[lhs], nil, lhs .. " is not mapped in diff buffer")
end

api.close()

print("navigation checks passed")
