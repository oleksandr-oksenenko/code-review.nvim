vim.opt.runtimepath:prepend(vim.fn.getcwd())

local api = require("code-review")
local comments = require("code-review.comments")
local diff = require("code-review.diff")
local sessions = require("code-review.sessions")
local state = require("code-review.state")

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

vim.notify = function() end

local storage = vim.fn.tempname()
api.setup({
  storage = { dir = storage },
  rendering = { signs = true, virtual_text = true, floats = true },
})

for _, name in ipairs({
  "CodeReviewAddComment",
  "CodeReviewAddFileComment",
  "CodeReviewEditComment",
  "CodeReviewDeleteComment",
  "CodeReviewToggleResolved",
  "CodeReviewNextComment",
  "CodeReviewPrevComment",
  "CodeReviewShowComment",
}) do
  assert_eq(vim.fn.exists(":" .. name), 2, name .. " registered")
end

local repo = vim.fn.tempname()
vim.fn.mkdir(repo, "p")
run(repo, { "git", "init" })
run(repo, { "git", "checkout", "-B", "main" })
run(repo, { "git", "config", "user.email", "phase6@example.invalid" })
run(repo, { "git", "config", "user.name", "Phase 6" })
write(repo .. "/a.lua", { "local a = 1", "local b = 2", "return a + b" })
run(repo, { "git", "add", "." })
run(repo, { "git", "commit", "-m", "initial" })
write(repo .. "/a.lua", { "local a = 1", "local b = 3", "return a + b", "" })

local session = sessions.create(
  { kind = "working_tree" },
  { { path = "a.lua", status = "modified", stats = { additions = 2, deletions = 1 } } },
  { repo_root = repo, branch = "main" }
)
state.set_session(session)
state.current_file = "a.lua"

local buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "local a = 1", "local b = 3", "return a + b", "" })
vim.api.nvim_set_current_buf(buf)
state.buffers.diff = buf
state.windows.diff = vim.api.nvim_get_current_win()
vim.api.nvim_win_set_cursor(0, { 2, 0 })

local line_comment = assert(comments.create({ type = "issue", body = "line problem" }))
assert_eq(line_comment.scope, "line", "line comment scope")
assert_eq(line_comment.anchor.file, "a.lua", "line comment file")
assert_eq(line_comment.anchor.side, "new", "line comment side")
assert_eq(line_comment.anchor.line_start, 2, "line comment start")

local range_comment = assert(comments.create({
  type = "suggestion",
  body = "range idea",
  line1 = 2,
  line2 = 3,
  range = 2,
}))
assert_eq(range_comment.scope, "range", "range comment scope")
assert_eq(range_comment.anchor.line_start, 2, "range start")
assert_eq(range_comment.anchor.line_end, 3, "range end")

local file_comment = assert(comments.create({ scope = "file", type = "note", body = "file note" }))
assert_eq(file_comment.scope, "file", "file comment scope")
assert_eq(file_comment.anchor.side, "none", "file comment side")

assert_eq(#api.list_comments(), 3, "comment count")
local loaded = assert(sessions.load(session.id))
assert_eq(#loaded.comments, 3, "comments persisted after creation")

local edited = assert(comments.edit({ id = line_comment.id, body = "edited problem" }))
assert_eq(edited.body, "edited problem", "comment edited")
local resolved = assert(comments.toggle_resolved({ id = line_comment.id }))
assert_eq(resolved.resolved, true, "comment resolved")
local unresolved = assert(comments.toggle_resolved({ id = line_comment.id }))
assert_eq(unresolved.resolved, false, "comment unresolved")
local deleted = assert(comments.delete({ id = file_comment.id }))
assert_eq(deleted.id, file_comment.id, "comment deleted")
assert_eq(#comments.list(), 2, "delete count")
loaded = assert(sessions.load(session.id))
assert_eq(#loaded.comments, 2, "mutation persisted")

local rendered = assert(comments.render("a.lua"))
assert_eq(rendered.signs, 2, "sign markers created")
assert_eq(rendered.virtual_text, 2, "virtual text markers created")
local marks =
  vim.api.nvim_buf_get_extmarks(buf, diff.comment_namespace(), 0, -1, { details = true })
assert_eq(#marks, 2, "extmark count")
assert_truthy(marks[1][4].virt_text, "virt text detail present")

api.setup({
  storage = { dir = storage },
  rendering = { signs = false, virtual_text = true, floats = false },
})
local rendered_no_signs = assert(comments.render("a.lua"))
assert_eq(rendered_no_signs.signs, 0, "disabled signs create no sign markers")
assert_eq(rendered_no_signs.virtual_text, 2, "virtual text still created")
marks = vim.api.nvim_buf_get_extmarks(buf, diff.comment_namespace(), 0, -1, { details = true })
assert_eq(marks[1][4].sign_text, nil, "sign text detail absent when signs disabled")
local float_win, float_err = comments.show({ id = line_comment.id })
assert_eq(float_win, nil, "disabled floats create no float")
assert_truthy(tostring(float_err):match("disabled"), "disabled float error")

api.setup({
  storage = { dir = storage },
  rendering = { signs = true, virtual_text = false, floats = true },
})
local rendered_no_virtual = assert(comments.render("a.lua"))
assert_eq(rendered_no_virtual.signs, 2, "signs still created")
assert_eq(rendered_no_virtual.virtual_text, 0, "disabled virtual text creates no virtual markers")
marks = vim.api.nvim_buf_get_extmarks(buf, diff.comment_namespace(), 0, -1, { details = true })
assert_eq(marks[1][4].virt_text, nil, "virt text detail absent when disabled")

local old_side = assert(comments.create({
  type = "question",
  body = "old side?",
  anchor = { scope = "line", file = "a.lua", side = "old", line_start = 1, line_end = 1 },
}))
assert_eq(old_side.anchor.side, "old", "old side association preserved")

local fallback = assert(comments.create({
  type = "note",
  body = "fallback file",
  anchor = { scope = "line", side = "new", line_start = 1 },
}))
assert_eq(fallback.anchor.file, "a.lua", "unsupported anchor falls back to current file")

print("phase6 comment checks passed")
