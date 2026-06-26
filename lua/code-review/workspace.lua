local state = require("code-review.state")

local M = {}

local function notify(message, level)
  vim.notify(message, level or vim.log.levels.INFO, { title = "code-review.nvim" })
end

local function sorted_files()
  local files = {}
  for _, file in pairs(state.files or {}) do
    if type(file) == "table" and file.path and file.path ~= "" then
      table.insert(files, file)
    end
  end
  table.sort(files, function(a, b)
    return a.path < b.path
  end)
  return files
end

local function current_index(files)
  if not state.current_file then
    return nil
  end
  for index, file in ipairs(files) do
    if file.path == state.current_file then
      return index
    end
  end
  return nil
end

local function ensure_session()
  if not state.session then
    notify("No active code review session.", vim.log.levels.WARN)
    return nil, "no active code review session"
  end
  return state.session
end

function M.open()
  local opened, err = require("code-review.diff").open_explorer(state.session)
  if not opened then
    notify("CodeDiff explorer could not open: " .. tostring(err), vim.log.levels.WARN)
    return nil, err
  end
  return opened
end

function M.close()
  require("code-review.diff").close()
  state.clear()
end

function M.refresh()
  local session = state.session
  if not session then
    notify("No active code review session to refresh.", vim.log.levels.WARN)
    return nil, "no active code review session"
  end

  local target = vim.deepcopy(session.target or { kind = "working_tree" })
  target.branch = nil
  local cwd = session.repo and session.repo.root or nil
  local files, err, meta = require("code-review.git").changed_files(target, { cwd = cwd })
  if not files then
    notify(err, vim.log.levels.ERROR)
    return nil, err
  end

  local refreshed, session_info_or_err =
    require("code-review.sessions").load_or_create(target, files, meta)
  if not refreshed then
    notify(session_info_or_err, vim.log.levels.ERROR)
    return nil, session_info_or_err
  end

  local selected = state.current_file
  state.set_session(refreshed)

  local _, diff_err = require("code-review.diff").open_explorer(state.session)
  if diff_err then
    notify("Could not refresh CodeDiff explorer: " .. diff_err, vim.log.levels.WARN)
  end

  if selected and state.files[selected] then
    state.current_file = selected
  end

  notify(string.format("Refreshed %d changed file(s).", #files), vim.log.levels.INFO)
  return refreshed
end

function M.select_file(path)
  local session, session_err = ensure_session()
  if not session then
    return nil, session_err
  end

  if not path or path == "" then
    notify("No changed file under cursor.", vim.log.levels.WARN)
    return nil, "no file selected"
  end

  if not (state.files or {})[path] then
    notify("Changed file is not in the active review: " .. tostring(path), vim.log.levels.WARN)
    return nil, "file is not in the active review"
  end

  state.current_file = path

  local opened, err = require("code-review.diff").open_file(session, path)
  if not opened then
    notify(
      "Selected " .. path .. ", but CodeDiff could not open it: " .. tostring(err),
      vim.log.levels.WARN
    )
    return path, err
  end

  notify("Selected " .. path .. ".", vim.log.levels.INFO)
  return path
end

local function select_by_offset(offset)
  local session, session_err = ensure_session()
  if not session then
    return nil, session_err
  end

  local files = sorted_files()
  if #files == 0 then
    notify("No changed files.", vim.log.levels.WARN)
    return nil, "no changed files"
  end

  if #files == 1 then
    notify("Only one changed file in this review.", vim.log.levels.INFO)
    return M.select_file(files[1].path)
  end

  local index = current_index(files)
  if not index then
    local first_index = offset > 0 and 1 or #files
    return M.select_file(files[first_index].path)
  end

  local next_index = index + offset
  if next_index < 1 then
    notify("Already at the first changed file.", vim.log.levels.INFO)
    return nil, "already at first changed file"
  elseif next_index > #files then
    notify("Already at the last changed file.", vim.log.levels.INFO)
    return nil, "already at last changed file"
  end

  return M.select_file(files[next_index].path)
end

function M.next_file()
  return select_by_offset(1)
end

function M.prev_file()
  return select_by_offset(-1)
end

function M.current_context()
  return {
    session = state.session,
    file = state.current_file,
  }
end

return M
