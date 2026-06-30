# code-review.nvim

Neovim-native code review workspace for local changes, commit ranges, and AI-agent edits.

`code-review.nvim` opens a lightweight review workspace with CodeDiff's changed-file explorer/sidebar, structured comments, persisted local sessions, and deterministic Markdown export for AI agents or teammates.

## Requirements

- Neovim 0.9+
- Git
- [codediff.nvim](https://github.com/esmuellert/codediff.nvim) for diff display
- Optional: [snacks.nvim](https://github.com/folke/snacks.nvim) is detected by health checks but is not required.

## Installation

Install this plugin and CodeDiff with your plugin manager.

### lazy.nvim

```lua
{
  "your-name/code-review.nvim",
  dependencies = {
    "esmuellert/codediff.nvim",
  },
  opts = {},
}
```

### packer.nvim

```lua
use({
  "esmuellert/codediff.nvim",
})

use({
  "your-name/code-review.nvim",
  requires = { "esmuellert/codediff.nvim" },
  config = function()
    require("code-review").setup({})
  end,
})
```

### vim-plug

```vim
Plug 'esmuellert/codediff.nvim'
Plug 'your-name/code-review.nvim'
```

```lua
require("code-review").setup({})
```

The plugin auto-runs `setup()` from `plugin/code-review.lua` with defaults so commands are available after loading. To configure it manually, set this before loading the plugin:

```lua
vim.g.code_review_auto_setup = false
```

Then call:

```lua
require("code-review").setup({
  -- your options
})
```

## Configuration

Defaults:

```lua
require("code-review").setup({
  diff = {
    provider = "codediff",
    layout = "split",
  },
  comments = {
    types = {
      issue = "Must-fix correctness, security, regression, or maintainability problem",
      suggestion = "Improvement or alternative approach",
      note = "Context or observation",
      question = "Question requiring an answer",
    },
    default_type = "issue",
  },
  storage = {
    dir = vim.fn.stdpath("data") .. "/code-review.nvim",
  },
  export = {
    include_context = true,
    context_lines = 3,
  },
  rendering = {
    signs = true,
    virtual_text = false,
    virtual_lines = true,
    floats = true,
  },
  git = {
    range_notation = "triple_dot", -- use base...target for ranges
  },
})
```

## Usage

Open a review from inside a Git work tree:

```vim
:CodeReview                         " same as :CodeReview open
:CodeReview open                    " unstaged tracked-file changes
:CodeReview open staged             " staged changes
:CodeReview open range main HEAD    " main...HEAD by default
:CodeReview open commit HEAD        " one commit
```

The workspace opens CodeDiff's own explorer/sidebar. Press `<CR>` in CodeDiff's explorer to select a file.

Add comments from the diff/current file buffer:

```vim
:CodeReview comment add    " line comment, or range comment with a visual range
```

Export comments as Markdown:

```vim
:CodeReview export preview
:CodeReview export clipboard
:CodeReview export review-feedback.md
```

Programmatic API example:

```lua
local review = require("code-review")
review.open({ kind = "working_tree" })
local markdown = review.export() -- returns Markdown when no destination is supplied
```

Note: `:CodeReview export` with no destination opens a preview. Use `:CodeReview export clipboard` to copy Markdown or `:CodeReview export path/to/review.md` to write a file.

## Commands

| Command | Description |
|---|---|
| `:CodeReview` | Open a review for unstaged working-tree changes. |
| `:CodeReview open` | Open a review for unstaged working-tree changes. |
| `:CodeReview open staged` | Open a review for staged changes. |
| `:CodeReview open range {base} {target}` | Open a revision range review. Uses `base...target` unless configured otherwise. |
| `:CodeReview open commit {commit}` | Open a review for a single commit. |
| `:CodeReview close` | Close the review workspace and clear in-memory state. |
| `:CodeReview refresh` | Rediscover changed files and refresh the active session and CodeDiff explorer. |
| `:CodeReview comment add` | Add a line comment, or a range comment when used with a visual range. |
| `:CodeReview comment edit` | Edit the comment under the cursor. |
| `:CodeReview comment delete` | Delete the comment under the cursor. |
| `:CodeReview comment resolve` | Toggle resolved/open state for the comment under the cursor. |
| `:CodeReview comment show` | Show the comment under the cursor in a float. |
| `:CodeReview comment next` | Jump to the next comment. |
| `:CodeReview comment prev` | Jump to the previous comment. |
| `:CodeReview export [path]` | Write Markdown to `path`; without `path`, opens preview. |
| `:CodeReview export clipboard` | Copy Markdown export to `+` and unnamed registers. |
| `:CodeReview export preview` | Open Markdown export in a scratch preview split. |
| `:CodeReview sessions` | List persisted sessions by update time. |
| `:CodeReview clear` | Delete persisted session JSON files and clear active state. |
| `:CodeReview health` | Run `:checkhealth code-review`. |

## Keymaps

`code-review.nvim` does not install review-buffer keymaps by default. Use the `:CodeReview ...` command interface for review actions. CodeDiff explorer mappings come from CodeDiff itself.

CodeDiff explorer/sidebar:

| Key | Action |
|---|---|
| `<CR>` | Select file under cursor using CodeDiff. |
| `i` | Toggle CodeDiff list/tree view. |
| `zR` / `zM` | Open / close CodeDiff tree folds. |

Comment markers render as sign-column markers and GitHub-style virtual-line
blocks under commented code by default. Compact end-of-line virtual text can be
enabled with `rendering.virtual_text`. Comment popups opened by
`:CodeReview comment show` can be closed with `q` or `<Esc>`.

When snacks.nvim is available, comment body prompts use Snacks input. Otherwise
they fall back to `vim.ui.input`.

## Session storage

Sessions are stored as JSON under:

```text
stdpath("data")/code-review.nvim/sessions/
```

The session id is derived from the repository root, branch, target kind, base revision, target revision, and range notation. Reopening the same review scope reloads its comments and updates the changed-file list. Comment changes save the session immediately.

Stored session data includes repository metadata, target metadata, changed files, comments, anchors, snippets when available, timestamps, and resolved state. It is local editor data; it is not submitted to GitHub/GitLab and is not committed unless you explicitly copy it into your repository.

Use `:CodeReview sessions` to list sessions and `:CodeReview clear` to remove all persisted sessions from the configured storage directory.

## Markdown export

Exports are deterministic and include target metadata, configured comment type definitions, summary counts, changed files, and sorted findings.

Example:

````markdown
# Code Review Feedback

## Target

- Repository: /Users/alex/project
- Branch: feature/login
- Target kind: range
- Base: main
- Target: HEAD
- Range notation: triple_dot

## Comment Types

- `issue`: Must-fix correctness, security, regression, or maintainability problem
- `note`: Context or observation
- `question`: Question requiring an answer
- `suggestion`: Improvement or alternative approach

## Summary

- Files changed: 2
- Comments: 2
- Open comments: 1
- Resolved comments: 1

## Changed Files

- `lua/auth.lua` — modified (+4/-1)
- `tests/auth_spec.lua` — added (+18/-0)

## Findings

1. [issue] [open] `lua/auth.lua:42` [new]

Return early when the token is missing; otherwise the nil value reaches the decoder.

Snippet:
```lua
local token = request.headers.authorization
local claims = decode(token)
return claims.sub
```

Suggestion:
```lua
if not token then
  return nil, "missing token"
end
```

2. [note] [resolved] `tests/auth_spec.lua`

Good coverage for the successful login path.
````

## Health checks

Run:

```vim
:checkhealth code-review
```

or:

```vim
:CodeReview health
```

The health check reports:

- Neovim version support
- Git executable and whether the current directory is inside a work tree
- CodeDiff availability via `:CodeDiff` or Lua module
- Optional Snacks availability
- Storage directory writability
- Selected diff configuration

A CodeDiff warning means session/comment/export functionality can still work, but changed-file navigation and diff display will not show the intended CodeDiff view.

## Troubleshooting

### No changed files are shown

- Confirm you are inside a Git work tree.
- `:CodeReview open` currently discovers unstaged tracked-file changes from `git diff`; untracked files are not included yet.
- Use `:CodeReview open staged` for staged changes.
- For ranges, verify both revisions exist: `git rev-parse main HEAD`.

### CodeDiff does not open

- Install and load `codediff.nvim`.
- Confirm `:CodeDiff` exists with `:echo exists(":CodeDiff")`.
- Run `:checkhealth code-review`.
- Deleted or missing files may be listed in CodeDiff but cannot always be opened through the public `:CodeDiff` command.

### Comments appear on the wrong line

CodeDiff does not currently expose stable public cursor-to-old/new-line metadata to this plugin. Anchors are best-effort and may use the current buffer line. Refreshing a review after large edits can make old anchors approximate.

### Export command appears to do nothing

Use `:CodeReview export preview`, `:CodeReview export clipboard`, or `:CodeReview export path/to/review.md`.

### Sessions are missing or stale

- Check `storage.dir` and `:checkhealth code-review` for writability.
- Sessions are scoped by repository, branch, target kind, base/target revisions, and range notation. Changing branches or target scope creates a different session id.
- Use `:CodeReview clear` if you want to remove all local review sessions.

## Current limitations

- Changed-file navigation is handled by CodeDiff's explorer/sidebar.
- Working-tree discovery uses `git diff`; untracked files are not included yet.
- CodeDiff integration is best-effort through the public `:CodeDiff` command plus guarded internal close probes. Exact old/new side and line mapping may be approximate.
- Markdown export is implemented. JSON export is not implemented.
- There is no reviewed/unreviewed state tracking.
- There is no GitHub/GitLab/forge submission integration.
- There is no custom fallback diff UI when CodeDiff is unavailable.
