vim.opt.runtimepath:prepend(vim.fn.getcwd())

local git = require("code-review.git")
require("code-review").setup({})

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
  vim.fn.writefile(lines, path)
end

local parsed = git.parse_name_status("M\0a.lua\0A\0b.lua\0D\0c.lua\0R100\0old.lua\0new.lua\0")
assert_eq(#parsed, 4, "name-status count")
assert_eq(parsed[1].status, "modified", "modified status")
assert_eq(parsed[2].status, "added", "added status")
assert_eq(parsed[3].status, "deleted", "deleted status")
assert_eq(parsed[4].status, "renamed", "renamed status")
assert_eq(parsed[4].old_path, "old.lua", "rename old path")
assert_eq(parsed[4].path, "new.lua", "rename new path")

local stats = git.parse_numstat(
  "2\t3\ta.lua" .. "\0" .. "-\t-\tbin.dat" .. "\0" .. "0\t0\t" .. "\0" .. "old.lua" .. "\0" .. "new.lua" .. "\0"
)
assert_eq(stats["a.lua"].additions, 2, "numstat additions")
assert_eq(stats["a.lua"].deletions, 3, "numstat deletions")
assert_eq(stats["bin.dat"].additions, nil, "binary additions")
assert_eq(stats["new.lua"].additions, 0, "rename numstat additions")

local tmp = vim.fn.tempname()
vim.fn.mkdir(tmp, "p")

run(tmp, { "git", "init" })
run(tmp, { "git", "checkout", "-B", "main" })
run(tmp, { "git", "config", "user.email", "phase2@example.invalid" })
run(tmp, { "git", "config", "user.name", "Phase 2" })
write(tmp .. "/a.txt", { "one" })
write(tmp .. "/base.txt", { "base" })
run(tmp, { "git", "add", "." })
run(tmp, { "git", "commit", "-m", "initial" })

local root = assert(git.repo_root(tmp))
assert_eq(vim.fn.resolve(root), vim.fn.resolve(tmp), "repo root")
assert_eq(assert(git.branch(tmp)), "main", "branch")

run(tmp, { "git", "checkout", "-B", "feature" })
write(tmp .. "/range.lua", { "local range = true" })
run(tmp, { "git", "add", "range.lua" })
run(tmp, { "git", "commit", "-m", "add range" })
run(tmp, { "git", "mv", "base.txt", "moved.txt" })
run(tmp, { "git", "commit", "-m", "rename base" })

write(tmp .. "/a.txt", { "one", "two" })
write(tmp .. "/staged.lua", { "local staged = true" })
run(tmp, { "git", "add", "staged.lua" })

local working = assert(git.changed_files({ kind = "working_tree" }, { cwd = tmp }))
assert_eq(#working, 1, "working tree count")
assert_eq(working[1].path, "a.txt", "working tree path")
assert_eq(working[1].status, "modified", "working tree status")
assert_truthy(working[1].stats, "working tree stats")

local staged = assert(git.changed_files({ kind = "staged" }, { cwd = tmp }))
assert_eq(#staged, 1, "staged count")
assert_eq(staged[1].path, "staged.lua", "staged path")
assert_eq(staged[1].status, "added", "staged status")

local commit = assert(git.changed_files({ kind = "commit", target = "HEAD" }, { cwd = tmp }))
assert_eq(#commit, 1, "commit count")
assert_eq(commit[1].status, "renamed", "commit rename status")
assert_eq(commit[1].old_path, "base.txt", "commit rename old path")
assert_eq(commit[1].path, "moved.txt", "commit rename new path")
assert_truthy(commit[1].stats, "commit rename stats")

local range, err, meta = git.changed_files(
  { kind = "range", base = "main", target = "HEAD" },
  { cwd = tmp }
)
assert(range, err)
assert_eq(meta.range, "main...HEAD", "range notation")
local by_path = {}
for _, file in ipairs(range) do
  by_path[file.path] = file
end
assert_eq(by_path["range.lua"].status, "added", "range added status")
assert_eq(by_path["moved.txt"].status, "renamed", "range renamed status")
assert_eq(by_path["moved.txt"].old_path, "base.txt", "range rename old path")
assert_truthy(by_path["moved.txt"].stats, "range rename stats")

local missing = vim.fn.tempname()
vim.fn.mkdir(missing, "p")
local files, non_git_err = git.changed_files({ kind = "working_tree" }, { cwd = missing })
assert_eq(files, nil, "non-git result")
assert_truthy(non_git_err and non_git_err:match("not inside a Git work tree"), "non-git error")

print("phase2 git checks passed")
