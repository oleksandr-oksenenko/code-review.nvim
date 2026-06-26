local M = {}

local registered = false

local function notify(message, level)
  vim.notify(message, level or vim.log.levels.INFO, { title = "code-review.nvim" })
end

local function api()
  return require("code-review")
end

local function not_implemented(feature)
  notify(feature .. " is not implemented yet (planned for a later phase).", vim.log.levels.WARN)
end

local function complete_file(arg_lead)
  return vim.fn.getcompletion(arg_lead, "file")
end

local command_specs = {
  CodeReviewOpen = {
    nargs = 0,
    desc = "Open a working tree code review",
    callback = function()
      api().open({ kind = "working_tree" })
    end,
  },
  CodeReviewOpenStaged = {
    nargs = 0,
    desc = "Open a staged changes code review",
    callback = function()
      api().open({ kind = "staged" })
    end,
  },
  CodeReviewOpenRange = {
    nargs = "+",
    desc = "Discover a PR-style revision range code review: {base}...{target}",
    callback = function(args)
      local parts = args.fargs
      if #parts ~= 2 then
        notify("Usage: :CodeReviewOpenRange {base} {target}", vim.log.levels.ERROR)
        return
      end
      api().open({ kind = "range", base = parts[1], target = parts[2] })
    end,
  },
  CodeReviewOpenCommit = {
    nargs = 1,
    desc = "Open a single commit code review",
    callback = function(args)
      api().open({ kind = "commit", target = args.args })
    end,
  },
  CodeReviewClose = {
    nargs = 0,
    desc = "Close the code review workspace",
    callback = function()
      api().close()
    end,
  },
  CodeReviewRefresh = {
    nargs = 0,
    desc = "Refresh the code review workspace",
    callback = function()
      api().refresh()
    end,
  },
  CodeReviewAddComment = {
    nargs = 0,
    range = true,
    desc = "Add a line or range comment",
    callback = function(args)
      api().add_comment({ line1 = args.line1, line2 = args.line2, range = args.range })
    end,
  },
  CodeReviewAddFileComment = {
    nargs = 0,
    desc = "Add a file-level comment",
    callback = function()
      api().add_comment({ scope = "file" })
    end,
  },
  CodeReviewEditComment = {
    nargs = 0,
    desc = "Edit the comment under cursor",
    callback = function()
      api().edit_comment()
    end,
  },
  CodeReviewDeleteComment = {
    nargs = 0,
    desc = "Delete the comment under cursor",
    callback = function()
      api().delete_comment()
    end,
  },
  CodeReviewToggleResolved = {
    nargs = 0,
    desc = "Toggle the resolved state of a comment",
    callback = function()
      api().toggle_resolved()
    end,
  },
  CodeReviewShowComment = {
    nargs = 0,
    desc = "Show the comment under cursor in a float",
    callback = function()
      api().show_comment()
    end,
  },
  CodeReviewNextComment = {
    nargs = 0,
    desc = "Jump to the next review comment",
    callback = function()
      api().next_comment()
    end,
  },
  CodeReviewPrevComment = {
    nargs = 0,
    desc = "Jump to the previous review comment",
    callback = function()
      api().prev_comment()
    end,
  },
  CodeReviewExport = {
    nargs = "?",
    complete = complete_file,
    desc = "Export review feedback to a Markdown file",
    callback = function(args)
      api().export({ path = args.args ~= "" and args.args or nil })
    end,
  },
  CodeReviewExportClipboard = {
    nargs = 0,
    desc = "Export review feedback to the clipboard",
    callback = function()
      api().export({ clipboard = true })
    end,
  },
  CodeReviewExportPreview = {
    nargs = 0,
    desc = "Preview exported review feedback",
    callback = function()
      api().export({ preview = true })
    end,
  },
  CodeReviewSessions = {
    nargs = 0,
    desc = "List persisted code review sessions",
    callback = function()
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
    end,
  },
  CodeReviewClear = {
    nargs = 0,
    desc = "Clear persisted code review sessions",
    callback = function()
      api().clear_sessions()
    end,
  },
  CodeReviewHealth = {
    nargs = 0,
    desc = "Run code-review.nvim health checks",
    callback = function()
      vim.cmd("checkhealth code-review")
    end,
  },
}

function M.setup()
  for name, spec in pairs(command_specs) do
    vim.api.nvim_create_user_command(name, spec.callback, {
      nargs = spec.nargs,
      range = spec.range,
      complete = spec.complete,
      desc = spec.desc,
      force = true,
    })
  end
  registered = true
end

function M.is_registered()
  return registered
end

return M
