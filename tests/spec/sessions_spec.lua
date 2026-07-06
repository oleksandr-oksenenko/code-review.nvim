vim.opt.runtimepath:prepend(vim.fn.getcwd())

local api = require("code-review")
local sessions = require("code-review.sessions")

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
  vim.fn.writefile(lines, path)
end

local function read(path)
  return table.concat(vim.fn.readfile(path), "\n")
end

local storage = vim.fn.tempname()
vim.fn.mkdir(storage, "p")
api.setup({ storage = { dir = storage } })

local repo = vim.fn.tempname()
vim.fn.mkdir(repo, "p")
run(repo, { "git", "init" })
run(repo, { "git", "checkout", "-B", "main" })
run(repo, { "git", "config", "user.email", "sessions@example.invalid" })
run(repo, { "git", "config", "user.name", "Sessions Spec" })
write(repo .. "/a.lua", { "return 1" })
run(repo, { "git", "add", "." })
run(repo, { "git", "commit", "-m", "initial" })
write(repo .. "/a.lua", { "return 2" })

local first = assert(api.open({ kind = "working_tree", cwd = repo }))
assert_truthy(first.session, "open returns session")
assert_eq(first.session.schema_version, 1, "schema version")
assert_eq(first.session.repo.root, vim.fn.resolve(repo), "session repo root")
assert_eq(first.session.target.kind, "working_tree", "session target kind")
assert_truthy(first.session.files["a.lua"], "session stores file map")

local path = sessions.path(first.session.id)
assert_eq(vim.fn.filereadable(path), 1, "session file exists")
assert_truthy(
  path:match("/code%-review%.nvim/sessions/") or path:match("/sessions/"),
  "session path"
)

first.session.comments = {
  {
    id = "comment-1",
    type = "issue",
    scope = "file",
    body = "persist me",
    anchor = { scope = "file", file = "a.lua", side = "none", stale = false },
    resolved = false,
  },
}
assert(api.save_current_session())

local second = assert(api.open({ kind = "working_tree", cwd = repo }))
assert_eq(second.session.id, first.session.id, "same target gets same id")
assert_eq(#second.session.comments, 1, "comments reload")
assert_eq(second.session.comments[1].body, "persist me", "comment body reloads")

write(repo .. "/a.lua", { "return 3", "-- refreshed" })
local refreshed = assert(api.open({ kind = "working_tree", cwd = repo }))
assert_eq(refreshed.session.id, first.session.id, "refreshed session id")
local persisted_refreshed = assert(sessions.load(first.session.id))
assert_eq(persisted_refreshed.files["a.lua"].stats.additions, 2, "refreshed files persisted")
assert_eq(persisted_refreshed.target.kind, "working_tree", "refreshed target persisted")

local listed = sessions.list()
assert_eq(#listed, 1, "list count")
assert_eq(listed[1].id, first.session.id, "list id")

write(sessions.dir() .. "/invalid.json", { "not json" })
write(sessions.dir() .. "/old.json", { '{"schema_version":0,"id":"old"}' })
local invalid = sessions.load("invalid")
assert_eq(invalid, nil, "invalid json load fails gracefully")
local old = sessions.load("old")
assert_eq(old, nil, "old schema load fails gracefully")
assert_eq(#sessions.list(), 1, "list skips invalid and old sessions")

local staged = sessions.create({ kind = "staged" }, {}, { repo_root = repo, branch = "main" })
local staged_path = sessions.path(staged.id)
write(staged_path, { "not json" })
local recreated, recreate_err = sessions.load_or_create(
  { kind = "staged" },
  {},
  { repo_root = repo, branch = "main" }
)
assert_eq(recreated, nil, "load_or_create does not overwrite invalid existing session")
assert_match(recreate_err, "invalid session JSON", "load_or_create surfaces invalid JSON")
assert_eq(read(staged_path), "not json", "invalid existing session is preserved")

local mismatch_path = sessions.dir() .. "/requested.json"
write(mismatch_path, { '{"schema_version":1,"id":"embedded","files":{},"comments":{},"review":{"rounds":{}}}' })
local mismatch, mismatch_err = sessions.load("requested")
assert_eq(mismatch, nil, "session id mismatch load fails")
assert_match(mismatch_err, "session id mismatch", "session id mismatch error")

local cleared = sessions.clear()
assert_eq(cleared, 5, "clear removes all json files")
assert_eq(#sessions.list(), 0, "list empty after clear")

local manual_a = sessions.session_id({
  repo_root = repo,
  branch = "main",
  target = { kind = "range", base = "main", target = "HEAD", range_notation = "triple_dot" },
})
local manual_b = sessions.session_id({
  repo_root = repo,
  branch = "main",
  target = { kind = "range", base = "main", target = "HEAD", range_notation = "triple_dot" },
})
local manual_c = sessions.session_id({
  repo_root = repo,
  branch = "main",
  target = { kind = "range", base = "main", target = "HEAD", range_notation = "double_dot" },
})
assert_eq(manual_a, manual_b, "session id deterministic")
assert_truthy(manual_a ~= manual_c, "range notation scopes session id")

print("session checks passed")
