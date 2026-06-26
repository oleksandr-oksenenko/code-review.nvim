local M = {}

local STATUS_MAP = {
  A = "added",
  C = "copied",
  D = "deleted",
  M = "modified",
  R = "renamed",
  T = "type_changed",
  U = "unmerged",
  X = "unknown",
  B = "broken",
}

local function trim(value)
  return (value or ""):gsub("%s+$", "")
end

local function split_nul(output)
  local items = {}
  output = tostring(output or "")
  local start = 1
  while true do
    local stop = output:find("\0", start, true)
    if not stop then
      break
    end
    table.insert(items, output:sub(start, stop - 1))
    start = stop + 1
  end
  return items
end

local function normalize_status(raw)
  raw = tostring(raw or "")
  local code = raw:sub(1, 1)
  return STATUS_MAP[code] or raw:lower()
end

local function run_git(args, opts)
  opts = opts or {}
  local cmd = { "git" }
  vim.list_extend(cmd, args)

  if vim.system then
    local result = vim.system(cmd, { cwd = opts.cwd, text = false }):wait()
    local stdout = result.stdout or ""
    local stderr = trim(result.stderr or "")
    if result.code ~= 0 then
      return nil, stderr ~= "" and stderr or ("git exited with code " .. result.code)
    end
    return stdout
  end

  local old_cwd
  if opts.cwd then
    old_cwd = vim.fn.getcwd()
    vim.cmd.lcd(vim.fn.fnameescape(opts.cwd))
  end
  local output = vim.fn.system(cmd)
  local code = vim.v.shell_error
  if old_cwd then
    vim.cmd.lcd(vim.fn.fnameescape(old_cwd))
  end
  if code ~= 0 then
    return nil, trim(output) ~= "" and trim(output) or ("git exited with code " .. code)
  end
  return output
end

local function git_or_error(args, opts)
  if vim.fn.executable("git") ~= 1 then
    return nil, "git executable not found"
  end
  return run_git(args, opts)
end

function M.repo_root(cwd)
  local out, err = git_or_error({ "rev-parse", "--show-toplevel" }, { cwd = cwd })
  if not out then
    return nil, "not inside a Git work tree: " .. err
  end
  return trim(out)
end

function M.branch(cwd)
  local out, err = git_or_error({ "branch", "--show-current" }, { cwd = cwd })
  if not out then
    return nil, err
  end

  local branch = trim(out)
  if branch ~= "" then
    return branch
  end

  out, err = git_or_error({ "rev-parse", "--short", "HEAD" }, { cwd = cwd })
  if not out then
    return nil, err
  end
  return trim(out)
end

function M.has_head(cwd)
  local out = git_or_error({ "rev-parse", "--verify", "HEAD" }, { cwd = cwd })
  return out ~= nil
end

function M.parse_name_status(output)
  local fields = split_nul(output)
  local files = {}
  local index = 1

  while index <= #fields do
    local raw_status = fields[index]
    index = index + 1
    if raw_status and raw_status ~= "" then
      local status = normalize_status(raw_status)
      local file = {
        status = status,
      }

      if status == "renamed" or status == "copied" then
        file.old_path = fields[index]
        file.path = fields[index + 1]
        index = index + 2
      else
        file.path = fields[index]
        index = index + 1
      end

      if file.path and file.path ~= "" then
        table.insert(files, file)
      end
    end
  end

  return files
end

local function parse_count(value)
  if value == "-" then
    return nil
  end
  return tonumber(value)
end

function M.parse_numstat(output)
  local fields = split_nul(output)
  local stats = {}
  local index = 1

  while index <= #fields do
    local header = fields[index]
    index = index + 1
    if header and header ~= "" then
      local additions, deletions, path = header:match("^([^\t]+)\t([^\t]+)\t(.*)$")
      if additions and deletions and path and path ~= "" then
        stats[path] = {
          additions = parse_count(additions),
          deletions = parse_count(deletions),
        }
      elseif additions and deletions then
        local old_path = fields[index]
        local new_path = fields[index + 1]
        if additions and deletions and old_path and new_path then
          stats[new_path] = {
            additions = parse_count(additions),
            deletions = parse_count(deletions),
          }
          index = index + 2
        end
      end
    end
  end

  return stats
end

local function attach_stats(files, stats)
  for _, file in ipairs(files) do
    file.stats = stats[file.path]
  end
  return files
end

local function diff_format_args(format_arg)
  return { "-M", format_arg, "-z" }
end

local function diff_args(target, stats)
  local format_arg = stats and "--numstat" or "--name-status"
  local args

  if target.kind == "working_tree" then
    args = { "diff" }
    vim.list_extend(args, diff_format_args(format_arg))
  elseif target.kind == "staged" then
    args = { "diff", "--cached" }
    vim.list_extend(args, diff_format_args(format_arg))
  elseif target.kind == "commit" then
    args = { "diff-tree", "--no-commit-id", "--root", "-r" }
    vim.list_extend(args, diff_format_args(format_arg))
    table.insert(args, target.target)
  elseif target.kind == "range" then
    local notation = target.range_notation or "triple_dot"
    local separator = notation == "double_dot" and ".." or "..."
    args = { "diff" }
    vim.list_extend(args, diff_format_args(format_arg))
    table.insert(args, target.base .. separator .. target.target)
  end

  return args
end

function M.range_expr(base, target, notation)
  notation = notation or "triple_dot"
  if notation == "triple_dot" then
    return base .. "..." .. target
  elseif notation == "double_dot" then
    return base .. ".." .. target
  end
  return nil, "unsupported git.range_notation: " .. tostring(notation)
end

function M.changed_files(target, opts)
  opts = opts or {}
  target = vim.tbl_extend("force", { kind = "working_tree" }, target or {})

  local root, err = M.repo_root(opts.cwd)
  if not root then
    return nil, err
  end

  if target.kind == "range" then
    if not target.base or not target.target then
      return nil, "range target requires base and target revisions"
    end
    target.range_notation = target.range_notation
      or (require("code-review.config").get().git or {}).range_notation
      or "triple_dot"
    local _, range_err = M.range_expr(target.base, target.target, target.range_notation)
    if range_err then
      return nil, range_err
    end
  elseif target.kind == "commit" then
    if not target.target then
      return nil, "commit target requires a revision"
    end
  elseif target.kind ~= "working_tree" and target.kind ~= "staged" then
    return nil, "unsupported review target kind: " .. tostring(target.kind)
  end

  local names, names_err = git_or_error(diff_args(target, false), { cwd = root })
  if not names then
    return nil, names_err
  end
  local stats_out = git_or_error(diff_args(target, true), { cwd = root })
  local files = M.parse_name_status(names)
  if stats_out then
    attach_stats(files, M.parse_numstat(stats_out))
  end

  table.sort(files, function(a, b)
    return a.path < b.path
  end)

  local branch = M.branch(root)

  return files,
    nil,
    {
      repo_root = root,
      branch = branch,
      range = target.kind == "range"
          and M.range_expr(target.base, target.target, target.range_notation)
        or nil,
    }
end

return M
