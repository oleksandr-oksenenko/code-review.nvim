local anchors = require("code-review.anchors")
local config = require("code-review.config")
local state = require("code-review.state")

local M = {}

local function notify(message, level)
  vim.notify(message, level or vim.log.levels.INFO, { title = "code-review.nvim" })
end

local function now()
  return os.date("!%Y-%m-%dT%H:%M:%SZ")
end

local function ensure_session()
  if not state.session then
    return nil, "no active code review session"
  end
  state.session.comments = type(state.session.comments) == "table" and state.session.comments or {}
  return state.session
end

local function comment_types()
  local types = {}
  for name in pairs((config.get().comments or {}).types or {}) do
    table.insert(types, name)
  end
  table.sort(types)
  if #types == 0 then
    return { "issue", "suggestion", "note", "question" }
  end
  return types
end

local function valid_type(kind)
  return ((config.get().comments or {}).types or {})[kind] ~= nil
end

local function default_type()
  local comments_config = config.get().comments or {}
  if valid_type(comments_config.default_type) then
    return comments_config.default_type
  end
  return "issue"
end

local function generate_id(session)
  session._comment_seq = tonumber(session._comment_seq or 0) + 1
  return string.format(
    "comment-%d-%s",
    session._comment_seq,
    vim.fn.sha256(tostring(vim.loop.hrtime())):sub(1, 8)
  )
end

local function persist_and_refresh(session)
  local path, err = require("code-review.sessions").save(session)
  if not path then
    return nil, err
  end
  M.render()
  if package.loaded["code-review.sidebar"] then
    pcall(require("code-review.sidebar").refresh, state.files)
  end
  return path
end

local function input_type(opts, cb)
  if opts.type then
    cb(opts.type)
    return
  end
  vim.ui.select(comment_types(), { prompt = "Comment type", default = default_type() }, cb)
end

local function snacks_input()
  local snacks = rawget(_G, "Snacks")
  if type(snacks) ~= "table" then
    local ok, module = pcall(require, "snacks")
    if ok then
      snacks = module
    end
  end

  local input = type(snacks) == "table" and snacks.input or nil
  if type(input) == "function" then
    return input
  end
  if type(input) == "table" and type(input.input) == "function" then
    return input.input
  end
  return nil
end

local function input_body(opts, cb)
  if opts.body then
    cb(opts.body)
    return
  end
  local input = snacks_input() or vim.ui.input
  input({ prompt = "Comment: ", default = opts.default }, cb)
end

local function normalize_create_opts(opts)
  opts = vim.deepcopy(opts or {})
  if opts.scope == "file" then
    opts.anchor = opts.anchor or anchors.file(opts.file)
  elseif opts.anchor then
    opts.anchor = anchors.normalize(opts.anchor, state.session)
  else
    local scope = opts.scope
    if not scope then
      scope = tonumber(opts.range or 0) > 0 and opts.line1 ~= opts.line2 and "range" or "line"
    end
    opts.anchor = anchors.from_cursor({
      scope = scope,
      file = opts.file,
      side = opts.side,
      line_start = opts.line_start or opts.line1,
      line_end = opts.line_end or opts.line2 or opts.line1,
      session = state.session,
    })
  end
  opts.scope = opts.anchor.scope
  return opts
end

function M.create(opts, callback)
  local session, session_err = ensure_session()
  if not session then
    notify(session_err, vim.log.levels.ERROR)
    return nil, session_err
  end

  opts = normalize_create_opts(opts)
  local created_comment = nil
  local created_err = nil
  input_type(opts, function(kind)
    if not kind or kind == "" then
      created_err = "comment type is required"
      if callback then
        callback(nil, created_err)
      end
      return
    end
    if not valid_type(kind) then
      kind = default_type()
    end

    input_body(opts, function(body)
      if not body or body == "" then
        created_err = "comment body is required"
        if callback then
          callback(nil, created_err)
        end
        return
      end
      local ts = now()
      local comment = {
        id = opts.id or generate_id(session),
        type = kind,
        scope = opts.scope,
        body = body,
        suggestion = opts.suggestion,
        anchor = opts.anchor,
        resolved = opts.resolved == true,
        created_at = ts,
        updated_at = ts,
      }
      table.insert(session.comments, comment)
      local _, save_err = persist_and_refresh(session)
      if save_err then
        for index = #session.comments, 1, -1 do
          if session.comments[index] == comment or session.comments[index].id == comment.id then
            table.remove(session.comments, index)
            break
          end
        end
        created_err = save_err
        notify(save_err, vim.log.levels.ERROR)
        if callback then
          callback(nil, save_err)
        end
        return
      end
      notify(
        "Added " .. kind .. " comment at " .. anchors.format(comment.anchor),
        vim.log.levels.INFO
      )
      created_comment = comment
      if callback then
        callback(comment)
      end
      return comment
    end)
  end)
  return created_comment, created_err
end

local function find_index(id)
  local session = ensure_session()
  if not session then
    return nil
  end
  for index, comment in ipairs(session.comments or {}) do
    if comment.id == id then
      return index, comment
    end
  end
  return nil
end

function M.get(id)
  local _, comment = find_index(id)
  return comment
end

function M.list(filter)
  filter = filter or {}
  local session = state.session
  local result = {}
  for _, comment in ipairs((session and session.comments) or {}) do
    local anchor = comment.anchor or {}
    if
      (not filter.file or anchor.file == filter.file)
      and (not filter.type or comment.type == filter.type)
      and (filter.resolved == nil or comment.resolved == filter.resolved)
      and (not filter.scope or comment.scope == filter.scope)
    then
      table.insert(result, comment)
    end
  end
  table.sort(result, function(a, b)
    local aa = a.anchor or {}
    local ba = b.anchor or {}
    if tostring(aa.file or "") ~= tostring(ba.file or "") then
      return tostring(aa.file or "") < tostring(ba.file or "")
    end
    if tonumber(aa.line_start or 0) ~= tonumber(ba.line_start or 0) then
      return tonumber(aa.line_start or 0) < tonumber(ba.line_start or 0)
    end
    return tostring(a.id or "") < tostring(b.id or "")
  end)
  return result
end

local function cursor_match(comment, file, line, side)
  local anchor = comment.anchor or {}
  if anchor.file ~= file then
    return false
  end
  if anchor.scope == "file" then
    return "fallback"
  end
  return line
    and anchor.line_start
    and line >= anchor.line_start
    and line <= (anchor.line_end or anchor.line_start)
    and (not side or not anchor.side or anchor.side == "none" or anchor.side == side)
end

function M.under_cursor_all()
  local session = state.session
  if not session then
    return nil, "no active code review session"
  end
  local cursor_anchor = anchors.from_cursor({ scope = "line", session = session })
  local file = cursor_anchor.file
  local line = cursor_anchor.line_start
  local side = cursor_anchor.side
  local matches = {}
  local fallback = {}
  for _, comment in ipairs(session.comments or {}) do
    local matched = cursor_match(comment, file, line, side)
    if matched == true then
      table.insert(matches, comment)
    elseif matched == "fallback" then
      table.insert(fallback, comment)
    end
  end
  if #matches > 0 then
    return matches
  end
  if #fallback > 0 then
    return fallback
  end
  return nil, "no comment under cursor"
end

function M.under_cursor()
  local comments, err = M.under_cursor_all()
  if not comments then
    return nil, err
  end
  return comments[1]
end

function M.edit(id_or_opts, callback)
  local opts = type(id_or_opts) == "table" and id_or_opts or { id = id_or_opts }
  local comment = nil
  if opts.id then
    comment = M.get(opts.id)
    if not comment then
      local err = "comment not found: " .. tostring(opts.id)
      notify(err, vim.log.levels.WARN)
      return nil, err
    end
  else
    comment = M.under_cursor()
  end
  if not comment then
    local err = "no comment to edit"
    notify(err, vim.log.levels.WARN)
    return nil, err
  end

  input_body({ body = opts.body, default = comment.body }, function(body)
    if not body or body == "" then
      if callback then
        callback(nil, "comment body is required")
      end
      return
    end
    local old_body = comment.body
    local old_updated_at = comment.updated_at
    comment.body = body
    comment.updated_at = now()
    local _, save_err = persist_and_refresh(state.session)
    if save_err then
      comment.body = old_body
      comment.updated_at = old_updated_at
      notify(save_err, vim.log.levels.ERROR)
      if callback then
        callback(nil, save_err)
      end
      return
    end
    notify("Updated comment " .. comment.id, vim.log.levels.INFO)
    if callback then
      callback(comment)
    end
  end)
  return comment
end

function M.delete(id_or_opts)
  local opts = type(id_or_opts) == "table" and id_or_opts or { id = id_or_opts }
  local session, session_err = ensure_session()
  if not session then
    notify(session_err, vim.log.levels.ERROR)
    return nil, session_err
  end
  local index, comment = nil, nil
  if opts.id then
    index, comment = find_index(opts.id)
    if not index then
      local err = "comment not found: " .. tostring(opts.id)
      notify(err, vim.log.levels.WARN)
      return nil, err
    end
  end
  if not index then
    comment = M.under_cursor()
    if comment then
      index = find_index(comment.id)
    end
  else
    comment = session.comments[index]
  end
  if not index then
    local err = "no comment to delete"
    notify(err, vim.log.levels.WARN)
    return nil, err
  end
  table.remove(session.comments, index)
  local _, save_err = persist_and_refresh(session)
  if save_err then
    table.insert(session.comments, index, comment)
    notify(save_err, vim.log.levels.ERROR)
    return nil, save_err
  end
  notify("Deleted comment " .. tostring(comment and comment.id or opts.id), vim.log.levels.INFO)
  return comment or true
end

function M.toggle_resolved(id_or_opts)
  local opts = type(id_or_opts) == "table" and id_or_opts or { id = id_or_opts }
  local comment = nil
  if opts.id then
    comment = M.get(opts.id)
    if not comment then
      local err = "comment not found: " .. tostring(opts.id)
      notify(err, vim.log.levels.WARN)
      return nil, err
    end
  else
    comment = M.under_cursor()
  end
  if not comment then
    local err = "no comment to resolve"
    notify(err, vim.log.levels.WARN)
    return nil, err
  end
  local old_resolved = comment.resolved
  local old_updated_at = comment.updated_at
  comment.resolved = not comment.resolved
  comment.updated_at = now()
  local _, save_err = persist_and_refresh(state.session)
  if save_err then
    comment.resolved = old_resolved
    comment.updated_at = old_updated_at
    notify(save_err, vim.log.levels.ERROR)
    return nil, save_err
  end
  notify((comment.resolved and "Resolved " or "Unresolved ") .. comment.id, vim.log.levels.INFO)
  return comment
end

function M.render(file)
  local session = state.session
  if not session then
    return nil, "no active code review session"
  end
  file = file or state.current_file
  local comments = file and M.list({ file = file }) or M.list()
  return require("code-review.diff").render_comment_markers(file, comments)
end

function M.show(opts)
  opts = opts or {}
  if (config.get().rendering or {}).floats == false then
    return nil, "comment floats are disabled"
  end
  local comments = nil
  if opts.id then
    local comment = M.get(opts.id)
    comments = comment and { comment } or nil
  else
    comments = M.under_cursor_all()
  end
  if not comments then
    return nil, "no comment under cursor"
  end

  local lines = {}
  for index, comment in ipairs(comments) do
    local anchor = comment.anchor or {}
    if index > 1 then
      table.insert(lines, "")
      table.insert(lines, "---")
      table.insert(lines, "")
    end
    table.insert(
      lines,
      string.format(
        "[%s] %s",
        comment.resolved and "resolved" or comment.type,
        anchors.format(anchor)
      )
    )
    table.insert(lines, "")
    vim.list_extend(lines, vim.split(comment.body or "", "\n", { plain = true }))
  end
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  local width = 0
  for _, line in ipairs(lines) do
    width = math.max(width, vim.fn.strdisplaywidth(line))
  end
  local previous_win = vim.api.nvim_get_current_win()
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "cursor",
    row = 1,
    col = 0,
    width = math.max(20, math.min(width + 2, 80)),
    height = math.min(#lines, 12),
    style = "minimal",
    border = "rounded",
    focusable = true,
  })
  local function close_float()
    if vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_win_close(win, true)
    end
    if vim.api.nvim_win_is_valid(previous_win) then
      vim.api.nvim_set_current_win(previous_win)
    end
  end
  vim.keymap.set("n", "q", close_float, { buffer = buf, silent = true, nowait = true })
  vim.keymap.set("n", "<Esc>", close_float, { buffer = buf, silent = true, nowait = true })
  state.windows.preview = win
  state.buffers.preview = buf
  return win, buf
end

local function sorted_navigable()
  local items = M.list()
  local current_file = state.current_file or ""
  local current_line = 0
  if vim.api.nvim_win_is_valid(vim.api.nvim_get_current_win()) then
    current_line = vim.api.nvim_win_get_cursor(0)[1]
  end
  return items, current_file, current_line
end

local function comment_position(comment)
  local anchor = comment.anchor or {}
  return tostring(anchor.file or ""),
    tonumber(anchor.line_start or 0) or 0,
    tostring(comment.id or "")
end

local function position_after_cursor(file, line, current_file, current_line)
  if file ~= current_file then
    return current_file < file
  end
  return line > current_line
end

local function position_before_cursor(file, line, current_file, current_line)
  if file ~= current_file then
    return file < current_file
  end
  return line < current_line
end

function M.jump(offset)
  local session, session_err = ensure_session()
  if not session then
    notify(session_err, vim.log.levels.ERROR)
    return nil, session_err
  end

  local items, current_file, current_line = sorted_navigable()
  if #items == 0 then
    notify("No comments.", vim.log.levels.WARN)
    return nil, "no comments"
  end
  offset = offset < 0 and -1 or 1
  local index = nil
  if offset < 0 then
    for i = #items, 1, -1 do
      local file, line = comment_position(items[i])
      if position_before_cursor(file, line, current_file, current_line) then
        index = i
        break
      end
    end
    if not index then
      notify("Already at the first comment.", vim.log.levels.INFO)
      return nil, "already at first comment"
    end
  else
    for i, comment in ipairs(items) do
      local file, line = comment_position(comment)
      if position_after_cursor(file, line, current_file, current_line) then
        index = i
        break
      end
    end
    if not index then
      notify("Already at the last comment.", vim.log.levels.INFO)
      return nil, "already at last comment"
    end
  end
  local comment = items[index]
  local opened, err = require("code-review.diff").jump_to_anchor(comment.anchor)
  if not opened then
    notify("Could not jump to comment: " .. tostring(err), vim.log.levels.WARN)
    return nil, err
  end
  notify("Jumped to comment " .. comment.id, vim.log.levels.INFO)
  return comment
end

return M
