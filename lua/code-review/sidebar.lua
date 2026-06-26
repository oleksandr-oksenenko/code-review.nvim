local config = require("code-review.config")
local state = require("code-review.state")

local M = {}

local line_maps = {}

local function sorted_files(files)
  local list = {}
  for _, file in pairs(files or {}) do
    if type(file) == "table" and file.path and file.path ~= "" then
      table.insert(list, file)
    end
  end
  table.sort(list, function(a, b)
    return a.path < b.path
  end)
  return list
end

local function new_dir_node(name)
  return {
    name = name,
    dirs = {},
    files = {},
  }
end

function M.build_tree(files)
  local root = new_dir_node("")

  for _, file in ipairs(sorted_files(files)) do
    local node = root
    local parts = vim.split(file.path, "/", { plain = true, trimempty = true })
    for index, part in ipairs(parts) do
      if index == #parts then
        table.insert(node.files, {
          name = part,
          path = file.path,
          file = file,
        })
      else
        node.dirs[part] = node.dirs[part] or new_dir_node(part)
        node = node.dirs[part]
      end
    end
  end

  return root
end

local function sorted_dir_names(node)
  local names = {}
  for name in pairs(node.dirs) do
    table.insert(names, name)
  end
  table.sort(names)
  return names
end

local function render_node(node, depth, lines, mapping)
  for _, dirname in ipairs(sorted_dir_names(node)) do
    local indent = string.rep("  ", depth)
    table.insert(lines, indent .. "▾ " .. dirname .. "/")
    render_node(node.dirs[dirname], depth + 1, lines, mapping)
  end

  table.sort(node.files, function(a, b)
    return a.name < b.name
  end)
  for _, entry in ipairs(node.files) do
    local indent = string.rep("  ", depth)
    table.insert(lines, indent .. entry.name)
    mapping[#lines] = entry.path
  end
end

function M.render(files)
  local lines = {
    " code-review",
    "────────────────────────",
  }
  local mapping = {}
  local tree = M.build_tree(files)

  if vim.tbl_isempty(tree.dirs) and #tree.files == 0 then
    table.insert(lines, " no changed files")
  else
    render_node(tree, 0, lines, mapping)
  end

  return lines, mapping
end

local function valid_win(win)
  return win and vim.api.nvim_win_is_valid(win)
end

local function valid_buf(buf)
  return buf and vim.api.nvim_buf_is_valid(buf)
end

local function set_keymaps(buf)
  local opts = { buffer = buf, silent = true, nowait = true }
  vim.keymap.set("n", "<CR>", function()
    require("code-review.workspace").select_file(M.file_under_cursor())
  end, vim.tbl_extend("force", opts, { desc = "Select changed file" }))
  vim.keymap.set("n", "q", function()
    require("code-review.workspace").close()
  end, vim.tbl_extend("force", opts, { desc = "Close code review" }))
  vim.keymap.set("n", "r", function()
    require("code-review.workspace").refresh()
  end, vim.tbl_extend("force", opts, { desc = "Refresh code review" }))
  vim.keymap.set("n", "]f", function()
    require("code-review.workspace").next_file()
  end, vim.tbl_extend("force", opts, { desc = "Next changed file" }))
  vim.keymap.set("n", "[f", function()
    require("code-review.workspace").prev_file()
  end, vim.tbl_extend("force", opts, { desc = "Previous changed file" }))
end

local function ensure_buffer()
  if valid_buf(state.buffers.sidebar) then
    return state.buffers.sidebar
  end

  local buf = vim.api.nvim_create_buf(false, true)
  state.buffers.sidebar = buf
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = "code-review-sidebar"
  vim.bo[buf].modifiable = false
  vim.api.nvim_buf_set_name(buf, "code-review://sidebar")
  set_keymaps(buf)
  return buf
end

local function ensure_window(buf)
  if valid_win(state.windows.sidebar) then
    if vim.api.nvim_win_get_buf(state.windows.sidebar) ~= buf then
      vim.api.nvim_win_set_buf(state.windows.sidebar, buf)
    end
    return state.windows.sidebar
  end

  local sidebar_config = config.get().sidebar or {}
  local width = sidebar_config.width or 36
  local position = sidebar_config.position or "left"
  local previous = vim.api.nvim_get_current_win()

  if position == "right" then
    vim.cmd("botright vertical " .. width .. "split")
  else
    vim.cmd("topleft vertical " .. width .. "split")
  end

  local win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(win, buf)
  vim.api.nvim_win_set_width(win, width)
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].signcolumn = "no"
  vim.wo[win].foldcolumn = "0"
  vim.wo[win].wrap = false
  state.windows.sidebar = win

  if valid_win(previous) and previous ~= win then
    vim.api.nvim_set_current_win(previous)
  end

  return win
end

function M.refresh(files)
  local buf = ensure_buffer()
  local lines, mapping = M.render(files or state.files)

  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  line_maps[buf] = mapping

  return buf, mapping
end

function M.open(files)
  local buf = M.refresh(files or state.files)
  local win = ensure_window(buf)
  return win, buf
end

function M.close()
  local sidebar_buf = state.buffers.sidebar
  if valid_win(state.windows.sidebar) then
    if #vim.api.nvim_list_wins() > 1 then
      pcall(vim.api.nvim_win_close, state.windows.sidebar, true)
    else
      local replacement = vim.api.nvim_create_buf(false, true)
      vim.api.nvim_win_set_buf(state.windows.sidebar, replacement)
    end
  end

  if valid_buf(sidebar_buf) then
    pcall(vim.api.nvim_buf_delete, sidebar_buf, { force = true })
  end
  line_maps[sidebar_buf] = nil
  state.windows.sidebar = nil
  state.buffers.sidebar = nil
end

function M.file_at_line(line, buf)
  buf = buf or state.buffers.sidebar
  local mapping = buf and line_maps[buf] or nil
  return mapping and mapping[line] or nil
end

function M.file_under_cursor()
  local win = state.windows.sidebar
  if not valid_win(win) then
    return nil
  end
  return M.file_at_line(vim.api.nvim_win_get_cursor(win)[1], vim.api.nvim_win_get_buf(win))
end

function M.is_open()
  return valid_win(state.windows.sidebar)
end

return M
