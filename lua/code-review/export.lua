local config = require("code-review.config")
local state = require("code-review.state")

local M = {}

local function notify(message, level)
  vim.notify(message, level or vim.log.levels.INFO, { title = "code-review.nvim" })
end

local function ensure_session(session)
  session = session or state.session
  if not session then
    return nil, "no active code review session"
  end
  session.files = type(session.files) == "table" and session.files or {}
  session.comments = type(session.comments) == "table" and session.comments or {}
  return session
end

local function sorted_keys(tbl)
  local keys = {}
  for key in pairs(tbl or {}) do
    table.insert(keys, key)
  end
  table.sort(keys, function(a, b)
    return tostring(a) < tostring(b)
  end)
  return keys
end

local function sorted_files(files)
  local result = {}
  for key, file in pairs(files or {}) do
    if type(file) == "table" then
      local item = vim.deepcopy(file)
      item.path = item.path or key
      table.insert(result, item)
    end
  end
  table.sort(result, function(a, b)
    return tostring(a.path or "") < tostring(b.path or "")
  end)
  return result
end

local function sorted_comments(comments)
  local result = vim.deepcopy(comments or {})
  table.sort(result, function(a, b)
    local aa = a.anchor or {}
    local ba = b.anchor or {}
    local af = tostring(aa.file or "")
    local bf = tostring(ba.file or "")
    if af ~= bf then
      return af < bf
    end
    local al = tonumber(aa.line_start or 0) or 0
    local bl = tonumber(ba.line_start or 0) or 0
    if al ~= bl then
      return al < bl
    end
    local ae = tonumber(aa.line_end or al) or al
    local be = tonumber(ba.line_end or bl) or bl
    if ae ~= be then
      return ae < be
    end
    local as = tostring(aa.side or "")
    local bs = tostring(ba.side or "")
    if as ~= bs then
      return as < bs
    end
    return tostring(a.id or "") < tostring(b.id or "")
  end)
  return result
end

local function count_files(files)
  local count = 0
  for _ in pairs(files or {}) do
    count = count + 1
  end
  return count
end

local function count_comments(comments)
  local open = 0
  local resolved = 0
  for _, comment in ipairs(comments or {}) do
    if comment.resolved then
      resolved = resolved + 1
    else
      open = open + 1
    end
  end
  return open, resolved
end

local function target_value(target, key)
  local value = target and target[key]
  if value == nil or value == "" then
    return "-"
  end
  return tostring(value)
end

local function append_multiline(lines, text)
  local parts = vim.split(tostring(text or ""), "\n", { plain = true })
  for _, part in ipairs(parts) do
    table.insert(lines, part)
  end
end

local function fence_block(lines, language, block_lines)
  table.insert(lines, "```" .. (language or ""))
  for _, line in ipairs(block_lines or {}) do
    table.insert(lines, tostring(line or ""))
  end
  table.insert(lines, "```")
end

local function snippet_lines(snippet)
  if type(snippet) == "string" then
    return vim.split(snippet, "\n", { plain = true })
  end
  if type(snippet) ~= "table" then
    return {}
  end
  local result = {}
  for _, key in ipairs({ "before", "lines", "after" }) do
    local value = snippet[key]
    if type(value) == "table" then
      for _, line in ipairs(value) do
        table.insert(result, tostring(line or ""))
      end
    elseif type(value) == "string" then
      table.insert(result, value)
    end
  end
  return result
end

local function suggestion_lines(suggestion)
  if type(suggestion) == "table" then
    local result = {}
    for _, line in ipairs(suggestion) do
      table.insert(result, tostring(line or ""))
    end
    return result
  end
  if type(suggestion) == "string" and suggestion ~= "" then
    return vim.split(suggestion, "\n", { plain = true })
  end
  return {}
end

local function file_language(file)
  local ext = tostring(file or ""):match("%.([%w_%-]+)$")
  return ext or ""
end

local function side_label(anchor)
  if anchor and anchor.side and anchor.side ~= "none" then
    return " [" .. anchor.side .. "]"
  end
  return ""
end

local function location_label(anchor)
  anchor = anchor or {}
  if anchor.scope == "review" then
    return "review"
  end
  local file = anchor.file or "<unknown>"
  if anchor.scope == "file" then
    return file
  end
  if anchor.scope == "range" and anchor.line_end and anchor.line_end ~= anchor.line_start then
    return string.format("%s:%s-%s", file, anchor.line_start, anchor.line_end)
  end
  return string.format("%s:%s", file, anchor.line_start or "?")
end

local function render_changed_files(lines, files)
  table.insert(lines, "## Changed Files")
  table.insert(lines, "")
  local sorted = sorted_files(files)
  if #sorted == 0 then
    table.insert(lines, "- None")
    table.insert(lines, "")
    return
  end
  for _, file in ipairs(sorted) do
    local stats = file.stats or {}
    local additions = stats.additions ~= nil and tostring(stats.additions) or "?"
    local deletions = stats.deletions ~= nil and tostring(stats.deletions) or "?"
    local renamed = file.old_path and (" from `" .. file.old_path .. "`") or ""
    table.insert(
      lines,
      string.format(
        "- `%s` — %s%s (+%s/-%s)",
        file.path or "<unknown>",
        file.status or "changed",
        renamed,
        additions,
        deletions
      )
    )
  end
  table.insert(lines, "")
end

local function render_comment_types(lines)
  table.insert(lines, "## Comment Types")
  table.insert(lines, "")
  local types = ((config.get().comments or {}).types or {})
  local keys = sorted_keys(types)
  if #keys == 0 then
    table.insert(lines, "- None configured")
  else
    for _, key in ipairs(keys) do
      table.insert(lines, string.format("- `%s`: %s", key, tostring(types[key])))
    end
  end
  table.insert(lines, "")
end

local function render_metadata(lines, session)
  local repo = session.repo or {}
  local target = session.target or {}
  table.insert(lines, "## Target")
  table.insert(lines, "")
  table.insert(lines, "- Repository: " .. tostring(repo.root or repo.name or "-"))
  table.insert(lines, "- Branch: " .. target_value(target, "branch"))
  table.insert(lines, "- Target kind: " .. target_value(target, "kind"))
  table.insert(lines, "- Base: " .. target_value(target, "base"))
  table.insert(lines, "- Target: " .. target_value(target, "target"))
  if target.range_notation ~= nil and target.range_notation ~= "" then
    table.insert(lines, "- Range notation: " .. tostring(target.range_notation))
  end
  table.insert(lines, "")
end

local function render_summary(lines, session)
  local open, resolved = count_comments(session.comments)
  table.insert(lines, "## Summary")
  table.insert(lines, "")
  table.insert(lines, "- Files changed: " .. tostring(count_files(session.files)))
  table.insert(lines, "- Comments: " .. tostring(#(session.comments or {})))
  table.insert(lines, "- Open comments: " .. tostring(open))
  table.insert(lines, "- Resolved comments: " .. tostring(resolved))
  table.insert(lines, "")
end

local function render_findings(lines, session)
  table.insert(lines, "## Findings")
  table.insert(lines, "")
  local comments = sorted_comments(session.comments)
  if #comments == 0 then
    table.insert(lines, "No comments recorded.")
    table.insert(lines, "")
    return
  end
  for index, comment in ipairs(comments) do
    local anchor = comment.anchor or {}
    local status = comment.resolved and "resolved" or "open"
    table.insert(
      lines,
      string.format(
        "%d. [%s] [%s] `%s`%s",
        index,
        comment.type or "comment",
        status,
        location_label(anchor),
        side_label(anchor)
      )
    )
    table.insert(lines, "")
    append_multiline(lines, comment.body or "")

    local snippet = snippet_lines(anchor.snippet)
    if #snippet > 0 then
      table.insert(lines, "")
      table.insert(lines, "Snippet:")
      fence_block(lines, file_language(anchor.file), snippet)
    end

    local suggestion = suggestion_lines(comment.suggestion)
    if #suggestion > 0 then
      table.insert(lines, "")
      table.insert(lines, "Suggestion:")
      fence_block(lines, file_language(anchor.file), suggestion)
    end

    table.insert(lines, "")
  end
end

function M.to_markdown(session, opts)
  session = assert(ensure_session(session))
  opts = opts or {}
  local lines = { "# Code Review Feedback", "" }
  render_metadata(lines, session)
  render_comment_types(lines)
  render_summary(lines, session)
  if opts.include_changed_files ~= false then
    render_changed_files(lines, session.files)
  end
  render_findings(lines, session)
  while #lines > 1 and lines[#lines] == "" and lines[#lines - 1] == "" do
    table.remove(lines)
  end
  return table.concat(lines, "\n") .. "\n"
end

function M.preview(session, opts)
  session = assert(ensure_session(session))
  local markdown = M.to_markdown(session, opts)
  local lines = vim.split(markdown, "\n", { plain = true })
  if lines[#lines] == "" then
    table.remove(lines)
  end

  local buf = vim.api.nvim_create_buf(false, true)
  local named = pcall(vim.api.nvim_buf_set_name, buf, "Code Review Export")
  if not named then
    pcall(vim.api.nvim_buf_set_name, buf, "Code Review Export " .. tostring(buf))
  end
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "markdown"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false

  vim.cmd("botright split")
  local win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(win, buf)
  state.windows.preview = win
  state.buffers.preview = buf
  notify("Opened code review export preview.", vim.log.levels.INFO)
  return markdown, win, buf
end

function M.clipboard(session, opts)
  session = assert(ensure_session(session))
  local markdown = M.to_markdown(session, opts)
  vim.fn.setreg("+", markdown)
  vim.fn.setreg('"', markdown)
  notify("Copied code review export to clipboard.", vim.log.levels.INFO)
  return markdown
end

function M.write_file(session, path, opts)
  session = assert(ensure_session(session))
  if not path or path == "" then
    return nil, "export path is required"
  end
  local markdown = M.to_markdown(session, opts)
  local expanded = vim.fn.fnamemodify(path, ":p")
  local dir = vim.fn.fnamemodify(expanded, ":h")
  if vim.fn.mkdir(dir, "p") ~= 1 and vim.fn.isdirectory(dir) ~= 1 then
    return nil, "could not create export directory: " .. dir
  end
  local file_lines = vim.split(markdown, "\n", { plain = true })
  if file_lines[#file_lines] == "" then
    table.remove(file_lines)
  end
  local ok, err = pcall(vim.fn.writefile, file_lines, expanded)
  if not ok then
    return nil, "could not write export file: " .. tostring(err)
  end
  notify("Wrote code review export to " .. expanded, vim.log.levels.INFO)
  return markdown, expanded
end

function M.export(opts)
  opts = opts or {}
  local session, err = ensure_session(opts.session)
  if not session then
    notify(err, vim.log.levels.ERROR)
    return nil, err
  end
  if opts.preview then
    return M.preview(session, opts)
  end
  if opts.clipboard then
    return M.clipboard(session, opts)
  end
  if opts.path then
    return M.write_file(session, opts.path, opts)
  end
  return M.to_markdown(session, opts)
end

return M
