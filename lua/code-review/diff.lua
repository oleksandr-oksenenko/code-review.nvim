local state = require("code-review.state")
local config = require("code-review.config")

local M = {}

local LAST_INTERNAL_ERROR = nil
local COMMENT_NS = vim.api.nvim_create_namespace("code-review-comments")

local function command_exists(name)
  return vim.fn.exists(":" .. name) == 2
end

local function module_available(name)
  local ok = pcall(require, name)
  return ok
end

local function valid_win(win)
  return win and vim.api.nvim_win_is_valid(win)
end

local function valid_buf(buf)
  return buf and vim.api.nvim_buf_is_valid(buf)
end

local function normalize_file(file)
  if type(file) == "table" then
    return file
  end
  if type(file) == "string" and file ~= "" then
    return (state.files or {})[file] or { path = file }
  end
  return nil
end

local function repo_root(session)
  return session and session.repo and session.repo.root or nil
end

local function absolute_path(session, file)
  local path = file and (file.path or file.old_path) or nil
  if not path or path == "" then
    return nil
  end
  if path:sub(1, 1) == "/" then
    return path
  end
  local root = repo_root(session) or vim.fn.getcwd()
  return root .. "/" .. path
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

local function capture_windows()
  local wins = {}
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    wins[win] = true
  end
  return wins
end

local function remember_diff_window(before)
  local chosen = nil
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if not before[win] and win ~= state.windows.sidebar then
      chosen = win
      break
    end
  end
  chosen = chosen or vim.api.nvim_get_current_win()

  if chosen and chosen ~= state.windows.sidebar and valid_win(chosen) then
    state.windows.diff = chosen
    state.buffers.diff = vim.api.nvim_win_get_buf(chosen)
  end
end

local function unsupported(message)
  return nil, message or "CodeDiff integration is unavailable"
end

local function code_review_target_args(session)
  local target = session and session.target or {}
  if target.kind == "range" and target.base and target.target then
    local expr = require("code-review.git").range_expr(
      target.base,
      target.target,
      target.range_notation or "triple_dot"
    )
    return expr and { expr } or {}
  elseif target.kind == "commit" and target.target then
    return { target.target }
  elseif target.kind == "staged" then
    -- CodeDiff does not expose a staged-only explorer command. Its default
    -- explorer shows staged and unstaged groups, while code-review.nvim keeps
    -- the persisted review session scoped to staged files.
    return {}
  end
  return {}
end

local function execute_codediff(args)
  if not command_exists("CodeDiff") then
    return unsupported("CodeDiff command :CodeDiff is not available")
  end
  local cmd = "CodeDiff"
  for _, arg in ipairs(args or {}) do
    cmd = cmd .. " " .. vim.fn.fnameescape(arg)
  end
  local ok, err = pcall(vim.cmd, cmd)
  if not ok then
    return nil, "CodeDiff failed: " .. tostring(err)
  end
  return { provider = "codediff", method = "explorer", args = args or {}, supported = true }
end

-- Public CodeDiff surface ----------------------------------------------------

function M.is_available()
  if command_exists("CodeDiff") then
    return true, "command"
  end
  if module_available("codediff") then
    return true, "module"
  end
  return false,
    "CodeDiff is not available; install esmuellert/codediff.nvim and ensure :CodeDiff is registered"
end

local function open_with_public_command(session, file)
  if not command_exists("CodeDiff") then
    return unsupported("CodeDiff command :CodeDiff is not available")
  end

  local path = absolute_path(session, file)
  if not path then
    return unsupported("cannot determine file path for diff")
  end
  if vim.fn.filereadable(path) ~= 1 then
    return unsupported("cannot open CodeDiff for missing file: " .. tostring(file.path or path))
  end

  local previous = vim.api.nvim_get_current_win()
  local before = capture_windows()

  local edit_ok, edit_err = pcall(vim.cmd.edit, vim.fn.fnameescape(path))
  if not edit_ok then
    return nil, "failed to edit file before CodeDiff: " .. tostring(edit_err)
  end

  local cmd_ok, cmd_err = pcall(vim.cmd.CodeDiff)
  if not cmd_ok then
    if valid_win(previous) then
      pcall(vim.api.nvim_set_current_win, previous)
    end
    return nil, "CodeDiff failed: " .. tostring(cmd_err)
  end

  remember_diff_window(before)
  pcall(require("code-review.comments").render, file.path)
  return {
    provider = "codediff",
    method = "public_command",
    file = file.path,
    supported = true,
  }
end

-- Internal CodeDiff probes ---------------------------------------------------
-- These calls are intentionally best-effort and isolated here because
-- codediff.nvim does not currently expose stable Lua APIs for arbitrary file
-- switching, close, refresh, or cursor-to-old/new-line mapping.

local function call_internal_close()
  LAST_INTERNAL_ERROR = nil
  local candidates = {
    { "codediff.view", { "close", "close_all", "teardown" } },
    { "codediff.session", { "close", "reset", "teardown" } },
    { "codediff", { "close" } },
  }

  for _, candidate in ipairs(candidates) do
    local ok, mod = pcall(require, candidate[1])
    if ok and type(mod) == "table" then
      for _, name in ipairs(candidate[2]) do
        if type(mod[name]) == "function" then
          local call_ok, result = pcall(mod[name])
          if call_ok then
            return true, candidate[1] .. "." .. name
          end
          LAST_INTERNAL_ERROR = tostring(result)
        end
      end
    end
  end

  return false, LAST_INTERNAL_ERROR
end

local function close_tracked_windows()
  local closed = false
  if valid_win(state.windows.diff) then
    pcall(vim.api.nvim_win_close, state.windows.diff, true)
    closed = true
  end
  if valid_buf(state.buffers.diff) then
    pcall(vim.api.nvim_buf_delete, state.buffers.diff, { force = true })
    closed = true
  end
  state.windows.diff = nil
  state.buffers.diff = nil
  return closed
end

-- Wrapper API ----------------------------------------------------------------

-- Open CodeDiff's own explorer/sidebar for the active review target.
function M.open_explorer(session)
  session = session or state.session
  if not session then
    return nil, "no active code review session"
  end

  local root = repo_root(session)
  if root and not require("code-review.git").has_head(root) then
    return nil,
      "CodeDiff requires an initial commit before its explorer can diff files against HEAD"
  end

  local available, availability = M.is_available()
  if not available then
    return nil, availability
  end

  local before = capture_windows()
  local result, err = execute_codediff(code_review_target_args(session))
  if not result then
    return nil, err
  end
  remember_diff_window(before)
  return result
end

function M.open_file(session, file)
  session = session or state.session
  file = normalize_file(file or state.current_file)
  if not session then
    return nil, "no active code review session"
  end
  if not file then
    return nil, "no file selected"
  end

  state.current_file = file.path

  local available, availability = M.is_available()
  if not available then
    return nil, availability
  end

  return open_with_public_command(session, file)
end

function M.close()
  local internal_ok, internal_method = call_internal_close()
  local tracked_ok = close_tracked_windows()
  if internal_ok or tracked_ok then
    return true, internal_method or "tracked_windows"
  end
  return nil, "no CodeDiff window or internal close API found"
end

function M.refresh_file(file)
  file = normalize_file(file or state.current_file)
  if not file then
    return nil, "no file selected"
  end

  M.close()
  return M.open_file(state.session, file)
end

local function infer_side(bufname)
  local lower = tostring(bufname or ""):lower()
  if lower:match("old") or lower:match("original") or lower:match("left") then
    return "old"
  end
  if lower:match("new") or lower:match("modified") or lower:match("right") then
    return "new"
  end
  return "new"
end

function M.get_cursor_anchor()
  local session = state.session
  if not session then
    return nil, "no active code review session"
  end

  local win = vim.api.nvim_get_current_win()
  local buf = vim.api.nvim_win_get_buf(win)
  local bufname = vim.api.nvim_buf_get_name(buf)
  local cursor = vim.api.nvim_win_get_cursor(win)
  local file = nil

  if state.current_file and (state.files or {})[state.current_file] then
    file = state.current_file
  else
    local rel = relative_to_repo(session, bufname)
    if rel and (state.files or {})[rel] then
      file = rel
    end
  end

  if not file then
    return nil, "cursor is not in a recognized CodeDiff review buffer"
  end

  return {
    file = file,
    side = infer_side(bufname),
    line = cursor[1],
    line_start = cursor[1],
    line_end = cursor[1],
    approximate = true,
    supported = false,
    source = "buffer_cursor",
    message = "Exact CodeDiff old/new line metadata is not exposed; using current buffer line",
  }
end

function M.jump_to_anchor(anchor)
  if type(anchor) ~= "table" or not anchor.file then
    return nil, "anchor.file is required"
  end

  if not state.session then
    return nil, "no active code review session"
  end
  if not (state.files or {})[anchor.file] then
    return nil, "comment file is not in the active review: " .. tostring(anchor.file)
  end

  local opened, err = M.open_file(state.session, anchor.file)
  if not opened then
    return nil, err
  end

  local line = tonumber(anchor.line or anchor.line_start)
  if line and valid_win(state.windows.diff) then
    local buf = vim.api.nvim_win_get_buf(state.windows.diff)
    local line_count = valid_buf(buf) and vim.api.nvim_buf_line_count(buf) or line
    pcall(
      vim.api.nvim_win_set_cursor,
      state.windows.diff,
      { math.min(math.max(line, 1), math.max(line_count, 1)), 0 }
    )
  end
  return opened
end

local function marker_line(comment)
  local anchor = comment.anchor or {}
  return math.max(tonumber(anchor.line_start or anchor.line or 1) or 1, 1) - 1
end

local function marker_text(comment)
  local status = comment.resolved and "resolved" or tostring(comment.type or "comment")
  local body = tostring(comment.body or "")
  body = body:gsub("\n.*", "")
  if #body > 40 then
    body = body:sub(1, 37) .. "..."
  end
  return string.format("● %s%s", status, body ~= "" and ": " .. body or "")
end

local function comment_status(comment)
  if comment.resolved then
    return "resolved"
  end
  return tostring(comment.type or "comment")
end

local function comment_block_lines(comment)
  local hl_group = comment.resolved and "Comment" or "DiagnosticInfo"
  local lines = {
    { { "  ┌─ " .. comment_status(comment), hl_group } },
  }

  for _, line in ipairs(vim.split(tostring(comment.body or ""), "\n", { plain = true })) do
    if line ~= "" then
      table.insert(lines, { { "  │ " .. line, hl_group } })
    end
  end

  if comment.suggestion and comment.suggestion ~= "" then
    table.insert(lines, { { "  │", hl_group } })
    table.insert(lines, { { "  │ suggestion:", hl_group } })
    for _, line in ipairs(vim.split(tostring(comment.suggestion), "\n", { plain = true })) do
      table.insert(lines, { { "  │   " .. line, hl_group } })
    end
  end

  table.insert(lines, { { "  └─", hl_group } })
  return lines
end

local function codediff_file_from_url(bufname)
  local _, _, path = tostring(bufname or ""):match("^codediff:///(.-)///([^/]+)/(.+)$")
  return path
end

local function is_codediff_buffer(buf)
  return tostring(vim.api.nvim_buf_get_name(buf)):match("^codediff:///") ~= nil
end

local function buffer_file(session, buf)
  if not valid_buf(buf) then
    return nil
  end

  local name = vim.api.nvim_buf_get_name(buf)
  local codediff_path = codediff_file_from_url(name)
  if codediff_path and codediff_path ~= "" then
    return codediff_path
  end

  return relative_to_repo(session, name)
end

local function marker_buffers(file)
  local session = state.session
  local entries = {}
  local seen = {}
  local has_working_file_buffer = false

  for _, win in ipairs(vim.api.nvim_list_wins()) do
    local buf = vim.api.nvim_win_get_buf(win)
    if file and buffer_file(session, buf) == file and not is_codediff_buffer(buf) then
      has_working_file_buffer = true
      break
    end
  end

  local function add(buf)
    if valid_buf(buf) and not seen[buf] then
      local side = nil
      if file and buffer_file(session, buf) == file then
        side = (has_working_file_buffer and is_codediff_buffer(buf)) and "old" or "new"
      end
      table.insert(entries, { buf = buf, side = side })
      seen[buf] = true
    end
  end

  for _, win in ipairs(vim.api.nvim_list_wins()) do
    local buf = vim.api.nvim_win_get_buf(win)
    if not file or buffer_file(session, buf) == file then
      add(buf)
    end
  end

  if #entries == 0 then
    add(state.buffers.diff)
  end
  if #entries == 0 then
    add(vim.api.nvim_get_current_buf())
  end

  return entries
end

local function place_marker(buf, comment, rendering)
  local line_count = math.max(vim.api.nvim_buf_line_count(buf), 1)
  local line = math.min(marker_line(comment), line_count - 1)
  local opts = {
    hl_group = comment.resolved and "Comment" or "DiagnosticInfo",
    right_gravity = false,
  }

  local wants_virtual_text = rendering.virtual_text ~= false
  local wants_virtual_lines = rendering.virtual_lines ~= false
  local wants_sign = rendering.signs ~= false
  if wants_virtual_text then
    opts.virt_text =
      { { marker_text(comment), comment.resolved and "Comment" or "DiagnosticInfo" } }
    opts.virt_text_pos = "eol"
  end
  if wants_virtual_lines then
    opts.virt_lines = comment_block_lines(comment)
  end
  if wants_sign then
    opts.sign_text = comment.resolved and "✓" or "●"
    opts.sign_hl_group = comment.resolved and "Comment" or "DiagnosticInfo"
    opts.number_hl_group = comment.resolved and "Comment" or "DiagnosticInfo"
  end

  local ok = pcall(vim.api.nvim_buf_set_extmark, buf, COMMENT_NS, line, 0, opts)
  if not ok and wants_sign then
    opts.sign_text = nil
    opts.sign_hl_group = nil
    ok = pcall(vim.api.nvim_buf_set_extmark, buf, COMMENT_NS, line, 0, opts)
  end

  return ok, wants_sign, wants_virtual_text, wants_virtual_lines
end

function M.render_comment_markers(file, comments)
  local entries = marker_buffers(file)
  if #entries == 0 then
    return nil, "no valid buffer for comment markers"
  end

  local buffers = {}
  for _, entry in ipairs(entries) do
    local buf = entry.buf
    table.insert(buffers, buf)
    vim.api.nvim_buf_clear_namespace(buf, COMMENT_NS, 0, -1)
  end

  local rendering = config.get().rendering or {}
  local signs_enabled = rendering.signs ~= false
  local virtual_text_enabled = rendering.virtual_text ~= false
  local virtual_lines_enabled = rendering.virtual_lines ~= false
  local created = {
    signs = 0,
    virtual_text = 0,
    virtual_lines = 0,
    floats = 0,
    namespace = COMMENT_NS,
    buffer = buffers[1],
    buffers = buffers,
  }

  if not signs_enabled and not virtual_text_enabled and not virtual_lines_enabled then
    return created
  end

  for _, entry in ipairs(entries) do
    local buf = entry.buf
    for _, comment in ipairs(comments or {}) do
      local anchor = comment.anchor or {}
      local side = anchor.side
      local side_matches = not entry.side or not side or side == "none" or side == entry.side
      if side_matches and (not file or not anchor.file or anchor.file == file) then
        local ok, wants_sign, wants_virtual_text, wants_virtual_lines =
          place_marker(buf, comment, rendering)
        if ok then
          if wants_virtual_text then
            created.virtual_text = created.virtual_text + 1
          end
          if wants_virtual_lines then
            created.virtual_lines = created.virtual_lines + 1
          end
          if wants_sign then
            created.signs = created.signs + 1
          end
        end
      end
    end
  end

  return created
end

function M.comment_namespace()
  return COMMENT_NS
end

return M
