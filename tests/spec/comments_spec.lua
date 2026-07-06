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
  rendering = { signs = true, virtual_text = true, virtual_lines = true, floats = true },
})

assert_eq(vim.fn.exists(":CodeReview"), 2, "CodeReview command registered")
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
  assert_eq(vim.fn.exists(":" .. name), 0, name .. " not registered")
end

local repo = vim.fn.tempname()
vim.fn.mkdir(repo, "p")
run(repo, { "git", "init" })
run(repo, { "git", "checkout", "-B", "main" })
run(repo, { "git", "config", "user.email", "comments@example.invalid" })
run(repo, { "git", "config", "user.name", "Comments Spec" })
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
  suggestion = "local b = 4\nreturn a + b",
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

local previous_snacks = package.loaded.snacks
local snacks_inputs = {}
package.loaded.snacks = {
  input = function(opts, cb)
    table.insert(snacks_inputs, opts)
    cb(opts.default or "snacks body")
  end,
}
local snacks_comment = assert(comments.create({ type = "question" }))
assert_eq(snacks_comment.body, "snacks body", "create uses Snacks input body")
local snacks_edited = assert(comments.edit({ id = snacks_comment.id }))
assert_eq(snacks_edited.body, "snacks body", "edit uses Snacks input default body")
assert_eq(#snacks_inputs, 2, "Snacks input used for create and edit")
assert_eq(snacks_inputs[1].prompt, "Comment: ", "Snacks create prompt")
assert_eq(snacks_inputs[2].default, "snacks body", "Snacks edit default")
comments.delete({ id = snacks_comment.id })
package.loaded.snacks = previous_snacks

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
assert_eq(rendered.virtual_lines, 2, "virtual line comment blocks created")
for _, lhs in ipairs({ "a", "e", "R", "K", "]f", "[f", "]c", "[c", "d" }) do
  local mapped = vim.fn.maparg(lhs, "n", false, true)
  assert_eq(mapped.lhs, nil, lhs .. " is not mapped in review buffers")
end
local shown_win, shown_buf = assert(comments.show({ id = line_comment.id }))
assert_truthy(vim.api.nvim_win_is_valid(shown_win), "comment float window opens")
assert_eq(vim.api.nvim_get_current_win(), shown_win, "comment float takes focus")
local float_maps = vim.api.nvim_buf_get_keymap(shown_buf, "n")
local close_maps = {}
for _, map in ipairs(float_maps) do
  close_maps[map.lhs] = true
end
assert_truthy(close_maps.q, "comment float has q close mapping")
assert_truthy(close_maps["<Esc>"], "comment float has escape close mapping")
vim.cmd("normal q")
assert_eq(vim.api.nvim_win_is_valid(shown_win), false, "q closes comment float")
local multi_win, multi_buf = assert(comments.show())
local multi_lines = table.concat(vim.api.nvim_buf_get_lines(multi_buf, 0, -1, false), "\n")
assert_truthy(multi_lines:match("edited problem"), "cursor hover shows line comment")
assert_truthy(multi_lines:match("range idea"), "cursor hover shows enclosing range comment")
vim.api.nvim_win_close(multi_win, true)
local marks =
  vim.api.nvim_buf_get_extmarks(buf, diff.comment_namespace(), 0, -1, { details = true })
assert_eq(#marks, 2, "extmark count")
assert_truthy(marks[1][4].virt_text, "virt text detail present")
assert_truthy(marks[1][4].virt_lines, "virt lines detail present")
local block_text = vim.inspect(marks[1][4].virt_lines)
assert_truthy(block_text:match("edited problem"), "virtual line block includes body")
assert_truthy(block_text:match("issue"), "virtual line block includes comment type")
local suggestion_block_text = vim.inspect(marks[2][4].virt_lines)
assert_truthy(suggestion_block_text:match("suggestion:"), "virtual line block labels suggestions")
assert_truthy(suggestion_block_text:match("local b = 4"), "virtual line block includes suggestion")

vim.api.nvim_buf_set_name(buf, repo .. "/a.lua")
local review_win = vim.api.nvim_get_current_win()
vim.cmd("rightbelow vsplit")
local old_win = vim.api.nvim_get_current_win()
local old_buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_win_set_buf(old_win, old_buf)
vim.api.nvim_buf_set_name(old_buf, "codediff:///" .. repo .. "///HEAD/a.lua")
vim.api.nvim_set_current_win(review_win)
local side_rendered = assert(comments.render("a.lua"))
assert_eq(side_rendered.signs, 2, "new-side comments render only on new pane")
assert_eq(
  #vim.api.nvim_buf_get_extmarks(old_buf, diff.comment_namespace(), 0, -1, {}),
  0,
  "new-side comments do not render on old CodeDiff pane"
)
vim.api.nvim_win_close(old_win, true)

api.setup({
  storage = { dir = storage },
  rendering = { signs = false, virtual_text = true, virtual_lines = true, floats = false },
})
local rendered_no_signs = assert(comments.render("a.lua"))
assert_eq(rendered_no_signs.signs, 0, "disabled signs create no sign markers")
assert_eq(rendered_no_signs.virtual_text, 2, "virtual text still created")
assert_eq(rendered_no_signs.virtual_lines, 2, "virtual lines still created")
marks = vim.api.nvim_buf_get_extmarks(buf, diff.comment_namespace(), 0, -1, { details = true })
assert_eq(marks[1][4].sign_text, nil, "sign text detail absent when signs disabled")
local float_win, float_err = comments.show({ id = line_comment.id })
assert_eq(float_win, nil, "disabled floats create no float")
assert_truthy(tostring(float_err):match("disabled"), "disabled float error")

api.setup({
  storage = { dir = storage },
  rendering = { signs = true, virtual_text = false, virtual_lines = false, floats = true },
})
local rendered_no_virtual = assert(comments.render("a.lua"))
assert_eq(rendered_no_virtual.signs, 2, "signs still created")
assert_eq(rendered_no_virtual.virtual_text, 0, "disabled virtual text creates no virtual markers")
assert_eq(rendered_no_virtual.virtual_lines, 0, "disabled virtual lines create no comment blocks")
marks = vim.api.nvim_buf_get_extmarks(buf, diff.comment_namespace(), 0, -1, { details = true })
assert_eq(marks[1][4].virt_text, nil, "virt text detail absent when disabled")
assert_eq(marks[1][4].virt_lines, nil, "virt lines detail absent when disabled")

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

print("comment checks passed")
