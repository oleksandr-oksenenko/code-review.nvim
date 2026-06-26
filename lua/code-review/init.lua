local config = require("code-review.config")
local state = require("code-review.state")

local M = {}

M._setup_done = false

local function notify(message, level)
  vim.notify(message, level or vim.log.levels.INFO, { title = "code-review.nvim" })
end

local function ensure_setup()
  if not M._setup_done then
    M.setup()
  end
end

local function setup_codediff_autocmds()
  local group = vim.api.nvim_create_augroup("code_review_codediff", { clear = true })

  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = "CodeDiffFileSelect",
    callback = function(args)
      local path = args.data and args.data.path
      if path and path ~= "" then
        state.current_file = path
        vim.schedule(function()
          pcall(require("code-review.comments").render, path)
        end)
      end
    end,
  })

  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = "CodeDiffOpen",
    callback = function()
      vim.schedule(function()
        pcall(require("code-review.comments").render, state.current_file)
      end)
    end,
  })
end

local function target_label(opts)
  if opts.kind == "range" then
    return "range " .. tostring(opts.base) .. "..." .. tostring(opts.target)
  elseif opts.kind == "commit" then
    return "commit " .. tostring(opts.target)
  elseif opts.kind == "staged" then
    return "staged changes"
  end
  return "working tree changes"
end

function M.setup(opts)
  M.config = config.setup(opts)
  require("code-review.commands").setup()
  setup_codediff_autocmds()
  M._setup_done = true
  return M.config
end

function M.open(opts)
  ensure_setup()
  opts = opts or { kind = "working_tree" }
  opts = vim.deepcopy(opts)
  local kind = opts.kind or "working_tree"
  local cwd = opts.cwd
  opts.cwd = nil

  if kind == "range" then
    opts.range_notation = opts.range_notation or (M.config.git or {}).range_notation
  end

  local files, err, meta = require("code-review.git").changed_files(opts, { cwd = cwd })
  if not files then
    notify(err, vim.log.levels.ERROR)
    return nil, err
  end

  local session, session_info_or_err =
    require("code-review.sessions").load_or_create(opts, files, meta)
  if not session then
    notify(session_info_or_err, vim.log.levels.ERROR)
    return nil, session_info_or_err
  end
  state.set_session(session)

  M._last_discovery = {
    target = vim.deepcopy(opts),
    files = files,
    meta = meta,
    session = session,
    session_info = session_info_or_err,
  }

  require("code-review.workspace").open()

  notify(
    string.format(
      "Discovered %d changed file(s) for %s; %s session.",
      #files,
      target_label(opts),
      session_info_or_err.loaded and "loaded" or "created"
    ),
    vim.log.levels.INFO
  )
  return M._last_discovery
end

function M.changed_files(opts)
  ensure_setup()
  return require("code-review.git").changed_files(opts)
end

function M.close()
  ensure_setup()
  require("code-review.workspace").close()
end

function M.refresh()
  ensure_setup()
  return require("code-review.workspace").refresh()
end

function M.export(opts)
  ensure_setup()
  return require("code-review.export").export(opts or {})
end

function M.add_comment(opts)
  ensure_setup()
  return require("code-review.comments").create(opts or {})
end

function M.list_comments()
  ensure_setup()
  return require("code-review.comments").list()
end

function M.edit_comment(opts)
  ensure_setup()
  return require("code-review.comments").edit(opts or {})
end

function M.delete_comment(opts)
  ensure_setup()
  return require("code-review.comments").delete(opts or {})
end

function M.toggle_resolved(opts)
  ensure_setup()
  return require("code-review.comments").toggle_resolved(opts or {})
end

function M.next_comment()
  ensure_setup()
  return require("code-review.comments").jump(1)
end

function M.prev_comment()
  ensure_setup()
  return require("code-review.comments").jump(-1)
end

function M.show_comment(opts)
  ensure_setup()
  return require("code-review.comments").show(opts or {})
end

function M.current_session()
  ensure_setup()
  return state.session
end

function M.save_session(session)
  ensure_setup()
  return require("code-review.sessions").save(session or state.session)
end

function M.save_current_session()
  ensure_setup()
  if not state.session then
    return nil, "no active code review session"
  end
  return require("code-review.sessions").save(state.session)
end

function M.list_sessions()
  ensure_setup()
  return require("code-review.sessions").list()
end

function M.clear_sessions()
  ensure_setup()
  local count = require("code-review.sessions").clear()
  notify(string.format("Cleared %d code review session(s).", count), vim.log.levels.INFO)
  if state.session then
    state.clear()
  end
  return count
end

function M.get_config()
  ensure_setup()
  return config.get()
end

return M
