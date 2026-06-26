vim.opt.runtimepath:prepend(vim.fn.getcwd())

local api = require("code-review")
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

api.setup({ storage = { dir = vim.fn.tempname() }, sidebar = { width = 28 } })

local files = {
  ["tests/sidebar_spec.lua"] = { path = "tests/sidebar_spec.lua", status = "added" },
  ["lua/code-review/init.lua"] = { path = "lua/code-review/init.lua", status = "modified" },
  ["README.md"] = { path = "README.md", status = "modified" },
}

local lines, mapping = sidebar.render(files)
assert_eq(lines[1], " code-review", "sidebar title")
assert_truthy(table.concat(lines, "\n"):match("▾ lua/"), "renders lua directory")
assert_truthy(table.concat(lines, "\n"):match("code%-review/"), "renders nested directory")
assert_truthy(table.concat(lines, "\n"):match("init%.lua"), "renders nested file")
assert_truthy(table.concat(lines, "\n"):match("README%.md"), "renders root file")

local mapped = {}
for _, path in pairs(mapping) do
  mapped[path] = true
end
assert_truthy(mapped["tests/sidebar_spec.lua"], "maps tests file line")
assert_truthy(mapped["lua/code-review/init.lua"], "maps lua file line")
assert_truthy(mapped["README.md"], "maps root file line")

state.set_session({ files = files })
local win_a, buf_a = sidebar.open()
assert_truthy(vim.api.nvim_win_is_valid(win_a), "sidebar window opens")
assert_truthy(vim.api.nvim_buf_is_valid(buf_a), "sidebar buffer opens")
assert_eq(vim.bo[buf_a].buftype, "nofile", "sidebar buftype")
assert_eq(vim.bo[buf_a].bufhidden, "wipe", "sidebar bufhidden")
assert_eq(vim.bo[buf_a].modifiable, false, "sidebar not modifiable")
local win_b, buf_b = sidebar.open()
assert_eq(win_b, win_a, "refresh/open reuses sidebar window")
assert_eq(buf_b, buf_a, "refresh/open reuses sidebar buffer")

local selected = assert(workspace.select_file("README.md"))
assert_eq(selected, "README.md", "select returns path")
assert_eq(state.current_file, "README.md", "select sets current file")
assert(workspace.next_file())
assert_truthy(state.current_file ~= nil, "next file selects a path")
assert(workspace.prev_file())
assert_truthy(state.current_file ~= nil, "previous file selects a path")
sidebar.close()

local repo = vim.fn.tempname()
vim.fn.mkdir(repo, "p")
run(repo, { "git", "init" })
run(repo, { "git", "checkout", "-B", "main" })
run(repo, { "git", "config", "user.email", "phase4@example.invalid" })
run(repo, { "git", "config", "user.name", "Phase 4" })
write(repo .. "/lua/example.lua", { "return 1" })
run(repo, { "git", "add", "." })
run(repo, { "git", "commit", "-m", "initial" })
write(repo .. "/lua/example.lua", { "return 2" })
write(repo .. "/tests/example_spec.lua", { "return true" })

local codediff_calls = 0
vim.api.nvim_create_user_command("CodeDiff", function()
  codediff_calls = codediff_calls + 1
end, { force = true })

local opened = assert(api.open({ kind = "working_tree", cwd = repo }))
assert_truthy(opened.session.files["lua/example.lua"], "api.open discovers changed file")
assert_eq(sidebar.is_open() and true or false, false, "api.open does not open custom sidebar")
assert_eq(codediff_calls, 1, "api.open opens CodeDiff explorer")
assert(workspace.refresh())
assert_eq(codediff_calls, 2, "workspace refresh reopens CodeDiff explorer")

api.close()

print("phase4 sidebar checks passed")
