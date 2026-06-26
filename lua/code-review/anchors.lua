local state = require("code-review.state")

local M = {}

local VALID_SCOPES = {
  line = true,
  range = true,
  file = true,
  review = true,
}

local VALID_SIDES = {
  old = true,
  new = true,
  none = true,
}

local function repo_root(session)
  return session and session.repo and session.repo.root or nil
end

local function relative_to_repo(session, path)
  if not path or path == "" then
    return nil
  end
  local root = repo_root(session)
  if root and root ~= "" then
    local resolved_root = vim.fn.resolve(root)
    local resolved_path = vim.fn.resolve(path)
    if resolved_path:sub(1, #resolved_root + 1) == resolved_root .. "/" then
      return resolved_path:sub(#resolved_root + 2)
    end
  end
  return vim.fn.fnamemodify(path, ":.")
end

local function current_file(session, opts)
  opts = opts or {}
  if opts.file and opts.file ~= "" then
    return opts.file
  end
  if state.current_file and state.current_file ~= "" then
    return state.current_file
  end
  local bufname = vim.api.nvim_buf_get_name(0)
  local rel = relative_to_repo(session, bufname)
  if rel and (session.files or {})[rel] then
    return rel
  end
  return rel
end

local function snippet_for(anchor, session)
  if anchor.scope == "review" or not anchor.file or anchor.side == "old" then
    return nil
  end

  local root = repo_root(session)
  local path = anchor.file
  if path:sub(1, 1) ~= "/" and root and root ~= "" then
    path = root .. "/" .. path
  end
  if vim.fn.filereadable(path) ~= 1 then
    return nil
  end

  local lines = vim.fn.readfile(path)
  local start_line = math.max(tonumber(anchor.line_start) or 1, 1)
  local end_line = math.max(tonumber(anchor.line_end) or start_line, start_line)
  local before = {}
  local selected = {}
  local after = {}
  for line = math.max(1, start_line - 2), start_line - 1 do
    table.insert(before, lines[line])
  end
  for line = start_line, math.min(end_line, #lines) do
    table.insert(selected, lines[line])
  end
  for line = end_line + 1, math.min(#lines, end_line + 2) do
    table.insert(after, lines[line])
  end
  return { before = before, lines = selected, after = after }
end

function M.normalize(anchor, session)
  session = session or state.session
  anchor = vim.deepcopy(anchor or {})
  anchor.scope = VALID_SCOPES[anchor.scope] and anchor.scope or "file"
  anchor.side = VALID_SIDES[anchor.side] and anchor.side or "none"

  if anchor.scope ~= "review" then
    anchor.file = anchor.file or current_file(session)
    if not anchor.file or anchor.file == "" then
      anchor.scope = "review"
      anchor.side = "none"
    end
  end

  if anchor.scope == "line" or anchor.scope == "range" then
    local start_line = tonumber(anchor.line_start or anchor.line)
      or vim.api.nvim_win_get_cursor(0)[1]
    local end_line = tonumber(anchor.line_end) or start_line
    if end_line < start_line then
      start_line, end_line = end_line, start_line
    end
    anchor.line_start = math.max(start_line, 1)
    anchor.line_end = math.max(end_line, anchor.line_start)
    anchor.scope = anchor.line_end > anchor.line_start and "range" or "line"
  elseif anchor.scope == "file" then
    anchor.line_start = nil
    anchor.line_end = nil
    anchor.side = anchor.side ~= "none" and anchor.side or "none"
  end

  anchor.stale = anchor.stale == true
  anchor.snippet = anchor.snippet or snippet_for(anchor, session)
  return anchor
end

function M.from_cursor(opts)
  opts = opts or {}
  local session = opts.session or state.session
  local ok, cursor_anchor_or_err = pcall(require("code-review.diff").get_cursor_anchor)
  local anchor = nil
  if ok and type(cursor_anchor_or_err) == "table" then
    anchor = {
      scope = opts.scope or "line",
      file = cursor_anchor_or_err.file,
      side = cursor_anchor_or_err.side or "new",
      line_start = cursor_anchor_or_err.line_start or cursor_anchor_or_err.line,
      line_end = cursor_anchor_or_err.line_end or cursor_anchor_or_err.line,
      original_line_start = cursor_anchor_or_err.original_line_start,
      original_line_end = cursor_anchor_or_err.original_line_end,
      hunk_header = cursor_anchor_or_err.hunk_header,
      approximate = cursor_anchor_or_err.approximate == true,
      supported = cursor_anchor_or_err.supported == true,
      source = cursor_anchor_or_err.source,
    }
  else
    anchor = {
      scope = opts.scope or "line",
      file = current_file(session, opts),
      side = opts.side or "new",
      line_start = opts.line_start or vim.api.nvim_win_get_cursor(0)[1],
      line_end = opts.line_end or opts.line_start or vim.api.nvim_win_get_cursor(0)[1],
      approximate = true,
      supported = false,
      source = "fallback_cursor",
      message = type(cursor_anchor_or_err) == "string" and cursor_anchor_or_err or nil,
    }
  end

  if opts.scope then
    anchor.scope = opts.scope
  end
  if opts.file then
    anchor.file = opts.file
  end
  if opts.side then
    anchor.side = opts.side
  end
  if opts.line_start then
    anchor.line_start = opts.line_start
  end
  if opts.line_end then
    anchor.line_end = opts.line_end
  end
  return M.normalize(anchor, session)
end

function M.file(file)
  return M.normalize({ scope = "file", file = file or current_file(state.session), side = "none" })
end

function M.format(anchor)
  anchor = anchor or {}
  if anchor.scope == "review" then
    return "review"
  end
  local file = anchor.file or "<unknown>"
  if anchor.scope == "file" then
    return file
  end
  local side = anchor.side and anchor.side ~= "none" and (" [" .. anchor.side .. "]") or ""
  if anchor.scope == "range" and anchor.line_end and anchor.line_end ~= anchor.line_start then
    return string.format("%s:%s-%s%s", file, anchor.line_start, anchor.line_end, side)
  end
  return string.format("%s:%s%s", file, anchor.line_start or "?", side)
end

return M
