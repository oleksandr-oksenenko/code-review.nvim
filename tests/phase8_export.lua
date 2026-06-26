vim.opt.runtimepath:prepend(vim.fn.getcwd())

local api = require("code-review")
local export = require("code-review.export")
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

vim.notify = function() end

local storage = vim.fn.tempname()
api.setup({
  storage = { dir = storage },
  comments = {
    types = {
      issue = "Must fix",
      note = "Context",
      suggestion = "Improvement",
    },
    default_type = "issue",
  },
})

assert_eq(vim.fn.exists(":CodeReview"), 2, "CodeReview command registered")
for _, name in ipairs({
  "CodeReviewExport",
  "CodeReviewExportClipboard",
  "CodeReviewExportPreview",
}) do
  assert_eq(vim.fn.exists(":" .. name), 0, name .. " not registered")
end

local session = {
  schema_version = 1,
  id = "phase8",
  repo = { root = "/tmp/repo", name = "repo" },
  target = {
    kind = "range",
    branch = "feature",
    base = "main",
    target = "HEAD",
    range_notation = "triple_dot",
  },
  files = {
    ["b.lua"] = { path = "b.lua", status = "modified", stats = { additions = 2, deletions = 1 } },
    ["a.lua"] = { path = "a.lua", status = "added", stats = { additions = 3, deletions = 0 } },
  },
  comments = {
    {
      id = "c-b-2",
      type = "issue",
      body = "Fix this later.",
      anchor = {
        scope = "line",
        file = "b.lua",
        side = "new",
        line_start = 2,
        line_end = 2,
        snippet = { before = { "local b = 1" }, lines = { "return b" }, after = { "" } },
      },
      resolved = true,
    },
    {
      id = "c-a-3",
      type = "suggestion",
      body = "Use a clearer name.",
      suggestion = "local total = a + b\nreturn total",
      anchor = { scope = "range", file = "a.lua", side = "new", line_start = 3, line_end = 4 },
      resolved = false,
    },
    {
      id = "c-a-1",
      type = "note",
      body = "File starts here.",
      anchor = { scope = "line", file = "a.lua", side = "old", line_start = 1, line_end = 1 },
      resolved = false,
    },
  },
}
state.set_session(session)

local markdown = assert(export.to_markdown(session))
assert_eq(markdown, export.to_markdown(session), "markdown deterministic")
assert_match(markdown, "# Code Review Feedback", "title present")
assert_match(markdown, "Repository: /tmp/repo", "repository metadata present")
assert_match(markdown, "Branch: feature", "branch metadata present")
assert_match(markdown, "Base: main", "base metadata present")
assert_match(markdown, "Target: HEAD", "target metadata present")
assert_match(markdown, "`issue`: Must fix", "comment type present")
assert_match(markdown, "Files changed: 2", "file count present")
assert_match(markdown, "Open comments: 2", "open summary present")
assert_match(markdown, "Resolved comments: 1", "resolved summary present")
assert_truthy(
  markdown:find("1. %[note%] %[open%] `a%.lua:1` %[old%]", 1)
    < markdown:find("2. %[suggestion%] %[open%] `a%.lua:3%-4` %[new%]", 1),
  "findings sorted within a.lua"
)
assert_truthy(
  markdown:find("2. %[suggestion%] %[open%] `a%.lua:3%-4` %[new%]", 1)
    < markdown:find("3. %[issue%] %[resolved%] `b%.lua:2` %[new%]", 1),
  "findings sorted by file"
)
assert_match(markdown, "Snippet:\n```lua\nlocal b = 1\nreturn b\n\n```", "snippet rendered")
assert_match(
  markdown,
  "Suggestion:\n```lua\nlocal total = a %+ b\nreturn total\n```",
  "suggestion rendered"
)

local preview_markdown, win, buf = assert(api.export({ preview = true }))
assert_eq(preview_markdown, markdown, "preview returns markdown")
assert_truthy(vim.api.nvim_win_is_valid(win), "preview window valid")
assert_truthy(vim.api.nvim_buf_is_valid(buf), "preview buffer valid")
assert_eq(vim.bo[buf].filetype, "markdown", "preview filetype")
assert_eq(state.buffers.preview, buf, "preview buffer stored")
local preview_lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
assert_eq(preview_lines[1], "# Code Review Feedback", "preview content")

local clipboard_markdown = assert(api.export({ clipboard = true }))
assert_eq(clipboard_markdown, markdown, "clipboard returns markdown")
assert_eq(vim.fn.getreg("+"), markdown, "clipboard register set")

local path = vim.fn.tempname() .. "/review.md"
local file_markdown, written_path = assert(api.export({ path = path }))
assert_eq(file_markdown, markdown, "file export returns markdown")
assert_eq(written_path, vim.fn.fnamemodify(path, ":p"), "file path expanded")
assert_eq(table.concat(vim.fn.readfile(path), "\n") .. "\n", markdown, "file content")

local command_path = vim.fn.tempname() .. "/command-review.md"
vim.cmd("CodeReview export " .. vim.fn.fnameescape(command_path))
assert_eq(vim.fn.filereadable(command_path), 1, "export command writes file")

print("phase8 export checks passed")
