local M = {
  session = nil,
  files = {},
  current_file = nil,
  windows = {
    sidebar = nil,
    diff = nil,
    preview = nil,
  },
  buffers = {
    sidebar = nil,
    diff = nil,
    preview = nil,
  },
}

function M.set_session(session)
  M.session = session
  M.files = session and session.files or {}
  if M.current_file and not M.files[M.current_file] then
    M.current_file = nil
  end
  return M.session
end

function M.clear()
  M.session = nil
  M.files = {}
  M.current_file = nil
  M.windows = { sidebar = nil, diff = nil, preview = nil }
  M.buffers = { sidebar = nil, diff = nil, preview = nil }
end

return M
