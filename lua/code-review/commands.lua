local M = {}

local registered = false

local function notify(message, level)
  vim.notify(message, level or vim.log.levels.INFO, { title = "code-review.nvim" })
end

local function api()
  return require("code-review")
end

local function usage(message)
  notify(message, vim.log.levels.ERROR)
end

local function complete_file(arg_lead)
  return vim.fn.getcompletion(arg_lead, "file")
end

local function filter_choices(choices, arg_lead)
  local matches = {}
  for _, choice in ipairs(choices) do
    if choice:sub(1, #arg_lead) == arg_lead then
      table.insert(matches, choice)
    end
  end
  return matches
end

local top_level = { "open", "close", "refresh", "comment", "export", "sessions", "clear", "health" }
local open_subcommands = { "staged", "range", "commit" }
local comment_subcommands = { "add", "edit", "delete", "resolve", "show", "next", "prev" }
local export_subcommands = { "preview", "clipboard" }

local comment_actions = {
  add = function(args)
    api().add_comment({ line1 = args.line1, line2 = args.line2, range = args.range })
  end,
  edit = function()
    api().edit_comment()
  end,
  delete = function()
    api().delete_comment()
  end,
  resolve = function()
    api().toggle_resolved()
  end,
  show = function()
    api().show_comment()
  end,
  next = function()
    api().next_comment()
  end,
  prev = function()
    api().prev_comment()
  end,
}

local function command_parts(cmd_line)
  local rest = cmd_line:gsub("^%s*CodeReview!?%s*", "")
  local parts = vim.split(rest, "%s+", { trimempty = true })
  if cmd_line:match("%s$") then
    table.insert(parts, "")
  end
  return parts
end

local function complete(arg_lead, cmd_line)
  local parts = command_parts(cmd_line)
  local first = parts[1] or ""
  local second = parts[2] or ""

  if #parts <= 1 then
    return filter_choices(top_level, arg_lead)
  end

  if first == "open" then
    if #parts == 2 then
      return filter_choices(open_subcommands, arg_lead)
    end
    return {}
  end

  if first == "comment" then
    if #parts == 2 then
      return filter_choices(comment_subcommands, arg_lead)
    end
    return {}
  end

  if first == "export" then
    if #parts == 2 then
      local matches = filter_choices(export_subcommands, arg_lead)
      vim.list_extend(matches, complete_file(arg_lead))
      return matches
    end
    if second ~= "preview" and second ~= "clipboard" then
      return complete_file(arg_lead)
    end
  end

  return {}
end

local function open_command(parts)
  local subcommand = parts[2]

  if not subcommand then
    api().open({ kind = "working_tree" })
    return
  end

  if subcommand == "staged" then
    if #parts ~= 2 then
      usage("Usage: :CodeReview open staged")
      return
    end
    api().open({ kind = "staged" })
  elseif subcommand == "range" then
    if #parts ~= 4 then
      usage("Usage: :CodeReview open range {base} {target}")
      return
    end
    api().open({ kind = "range", base = parts[3], target = parts[4] })
  elseif subcommand == "commit" then
    if #parts ~= 3 then
      usage("Usage: :CodeReview open commit {commit}")
      return
    end
    api().open({ kind = "commit", target = parts[3] })
  else
    usage("Unknown open subcommand: " .. subcommand)
  end
end

local function comment_command(parts, args)
  local action = comment_actions[parts[2]]
  if not action then
    usage("Usage: :CodeReview comment {add|edit|delete|resolve|show|next|prev}")
    return
  end
  action(args)
end

local function export_command(parts)
  local target = parts[2]

  if not target or target == "" or target == "preview" then
    api().export({ preview = true })
  elseif target == "clipboard" then
    api().export({ clipboard = true })
  else
    api().export({ path = table.concat(parts, " ", 2) })
  end
end

local function list_sessions()
  local sessions = api().list_sessions()
  if #sessions == 0 then
    notify("No persisted code review sessions.", vim.log.levels.INFO)
    return
  end

  local lines = {}
  for _, session in ipairs(sessions) do
    table.insert(
      lines,
      string.format(
        "%s %s %s %s",
        session.updated_at or "",
        session.repo and session.repo.name or "<unknown>",
        session.target and session.target.kind or "<unknown>",
        session.id or ""
      )
    )
  end
  notify(table.concat(lines, "\n"), vim.log.levels.INFO)
end

local function dispatch(args)
  local parts = args.fargs
  local command = parts[1]

  if not command then
    open_command({ "open" })
  elseif command == "open" then
    open_command(parts)
  elseif command == "close" then
    api().close()
  elseif command == "refresh" then
    api().refresh()
  elseif command == "comment" then
    comment_command(parts, args)
  elseif command == "export" then
    export_command(parts)
  elseif command == "sessions" then
    list_sessions()
  elseif command == "clear" then
    api().clear_sessions()
  elseif command == "health" then
    vim.cmd("checkhealth code-review")
  else
    usage("Usage: :CodeReview {open|close|refresh|comment|export|sessions|clear|health}")
  end
end

function M.setup()
  vim.api.nvim_create_user_command("CodeReview", dispatch, {
    nargs = "*",
    range = true,
    complete = complete,
    desc = "Code review workspace commands",
    force = true,
  })
  registered = true
end

function M.is_registered()
  return registered
end

return M
