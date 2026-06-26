# code-review.nvim Implementation Plan

## Overview

`code-review.nvim` is a Neovim-native code review workspace for local changes, commit ranges, and AI-agent edits. The MVP should focus on a practical, reliable local workflow:

1. Open a review for working tree, staged changes, or a revision range.
2. Show changed files in a tree-view left sidebar.
3. Display selected file diffs using CodeDiff.
4. Add structured comments on files, lines, and ranges.
5. Persist review sessions under Neovim data storage.
6. Export review feedback as deterministic AI-friendly Markdown.

The repository is currently essentially empty except `docs/PRODUCT.md`, so the first implementation should prioritize simple, idiomatic Lua module boundaries over premature abstraction.

## Recommended repository structure

```text
.
├── README.md
├── PLAN.md
├── LICENSE
├── stylua.toml
├── .luarc.json
├── doc/
│   └── code-review.nvim.txt
├── docs/
│   └── PRODUCT.md
├── lua/
│   └── code-review/
│       ├── init.lua
│       ├── config.lua
│       ├── commands.lua
│       ├── health.lua
│       ├── workspace.lua
│       ├── git.lua
│       ├── diff.lua
│       ├── sidebar.lua
│       ├── comments.lua
│       ├── anchors.lua
│       ├── sessions.lua
│       ├── export.lua
│       ├── ui.lua
│       ├── keymaps.lua
│       ├── state.lua
│       └── util.lua
├── plugin/
│   └── code-review.lua
├── tests/
│   ├── minimal_init.lua
│   ├── spec/
│   │   ├── anchors_spec.lua
│   │   ├── comments_spec.lua
│   │   ├── export_spec.lua
│   │   ├── git_spec.lua
│   │   └── sessions_spec.lua
│   └── fixtures/
│       └── sample-session.json
└── scripts/
    ├── test.sh
    └── lint.sh
```

Structure notes:

- `plugin/code-review.lua` should only register lightweight startup behavior.
- `lua/code-review/init.lua` should expose the public API.
- Keep serialization, anchors, comments, and export testable without live Neovim windows where possible.
- Keep UI-specific logic in `sidebar.lua`, `workspace.lua`, `ui.lua`, and `diff.lua`.

## Architecture and module responsibilities

### `lua/code-review/init.lua`

Public plugin entrypoint.

- Expose `setup(opts)`.
- Merge user config with defaults.
- Initialize commands and optional keymaps.
- Expose a small programmatic API.

Suggested API:

```lua
local M = {}

function M.setup(opts) end
function M.open(opts) end
function M.close() end
function M.refresh() end
function M.export(opts) end
function M.add_comment(opts) end
function M.list_comments() end

return M
```

### `lua/code-review/config.lua`

- Define default options.
- Validate option types.
- Normalize user config.
- Store active config.

Suggested defaults:

```lua
{
  diff = {
    provider = "codediff",
    layout = "split",
  },
  sidebar = {
    width = 36,
    position = "left",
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
  keymaps = {
    enabled = true,
  },
  export = {
    include_context = true,
    context_lines = 3,
  },
  rendering = {
    signs = true,
    virtual_text = true,
    floats = true,
  },
  git = {
    range_notation = "triple_dot", -- use base...target PR-style semantics
  },
}
```

### `lua/code-review/commands.lua`

- Register all `:CodeReview...` commands.
- Parse command arguments.
- Delegate to public API or workspace module.
- Keep command callbacks thin.

Initial commands:

```text
:CodeReviewOpen
:CodeReviewOpenStaged
:CodeReviewOpenRange {base} {target}
:CodeReviewOpenCommit {commit}
:CodeReviewClose
:CodeReviewRefresh
:CodeReviewAddComment
:CodeReviewAddFileComment
:CodeReviewEditComment
:CodeReviewDeleteComment
:CodeReviewToggleResolved
:CodeReviewNextComment
:CodeReviewPrevComment
:CodeReviewExport
:CodeReviewExportClipboard
:CodeReviewExportPreview
:CodeReviewSessions
:CodeReviewClear
```

### `lua/code-review/workspace.lua`

Top-level review workspace orchestration.

- Manage lifecycle of sidebar and diff windows.
- Open review sessions.
- Track the currently selected file.
- Coordinate refreshes.
- Route keymap actions.
- Keep sidebar and diff synchronized.

Core functions:

```lua
workspace.open(opts)
workspace.close()
workspace.refresh()
workspace.select_file(path)
workspace.next_file()
workspace.prev_file()
workspace.current_context()
```

### `lua/code-review/state.lua`

In-memory active session state.

```lua
{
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
  },
}
```

### `lua/code-review/git.lua`

- Detect repository root.
- Detect branch.
- Build file change lists.
- Get diffs for working tree, staged changes, commit, or range.
- Resolve file statuses and snippets for export where possible.

Initial supported targets:

```lua
{ kind = "working_tree" }
{ kind = "staged" }
{ kind = "range", base = "main", target = "HEAD" }
{ kind = "commit", target = "abc123" }
```

Use `vim.system()` where available, with fallback to `vim.fn.systemlist()` if needed.

### `lua/code-review/diff.lua`

CodeDiff integration wrapper.

- Detect whether CodeDiff is installed.
- Open a diff for the selected file.
- Support old/new side awareness where CodeDiff exposes it.
- Provide current cursor anchor information.
- Apply comment signs/highlights/virtual text to diff buffers if feasible.
- Hide CodeDiff API details from the rest of the plugin.

Public wrapper functions:

```lua
diff.is_available()
diff.open_file(session, file)
diff.close()
diff.refresh_file(file)
diff.get_cursor_anchor()
diff.jump_to_anchor(anchor)
diff.render_comment_markers(file, comments)
```

MVP strategy:

- Treat CodeDiff as required for diff display.
- Fail gracefully with a clear message if missing.
- Keep integration behind this wrapper so the provider can change later.
- Expect some integration to rely on CodeDiff internals unless its public API grows.

### `lua/code-review/sidebar.lua`

Changed-file tree sidebar.

- Create a left scratch window.
- Render changed files as a tree for navigation.
- Do not render review state, comment counts, or issue markers in the MVP sidebar.
- Optionally include basic Git status only if it is trivial for the chosen implementation.
- Handle cursor movement and selection.
- Support next/previous file navigation.
- Refresh when the changed-file list changes.

Suggested line format:

```text
 code-review
────────────────────────
▾ lua/
  foo.lua
  bar.lua
▾ tests/
  foo_spec.lua
```

Use a normal scratch buffer with `buftype=nofile`, `bufhidden=wipe`, and `modifiable=false`.

### `lua/code-review/comments.lua`

- Create comments.
- Edit comments.
- Delete comments.
- Resolve/unresolve comments.
- Query comments by file, type, anchor, or status.
- Maintain timestamps.
- Validate comment objects.

Supported scopes:

- `line`
- `range`
- `file`
- `review`

Supported default types:

- `issue`
- `suggestion`
- `note`
- `question`

MVP input can use `vim.ui.select()` for type and `vim.ui.input()` for body. A multiline editor can come later.

### `lua/code-review/anchors.lua`

- Convert current diff cursor position into stable anchor data.
- Represent file, side, line, range, and optional hunk metadata.
- Support stale-anchor detection after refresh.
- Format anchors for display and export.

Suggested anchor model:

```lua
{
  scope = "line" | "range" | "file" | "review",
  file = "lua/foo.lua",
  side = "new" | "old" | "none",
  line_start = 42,
  line_end = 45,
  original_line_start = 40,
  original_line_end = 43,
  hunk_header = "@@ -38,7 +38,9 @@",
  snippet = {
    before = {},
    lines = {},
    after = {},
  },
  stale = false,
}
```

MVP can store line numbers and snippets without advanced re-anchoring. Refresh can mark comments as potentially stale if file status or diff context changed.

### `lua/code-review/sessions.lua`

- Build deterministic session IDs.
- Load and save sessions as JSON.
- List known sessions.
- Clear sessions.
- Migrate old session schema versions.
- Write atomically where possible.

Storage path:

```text
stdpath("data")/code-review.nvim/sessions/
```

Session ID should be scoped by repository root, branch, review target kind, base revision, and target revision.

### `lua/code-review/export.lua`

- Render AI-friendly Markdown.
- Include type definitions.
- Include findings in deterministic order.
- Include file path, side, line or range, snippets, and suggestions.
- Export to preview buffer, clipboard, and file.
- Eventually export JSON.

Initial functions:

```lua
export.to_markdown(session, opts)
export.preview(session, opts)
export.clipboard(session, opts)
export.write_file(session, path, opts)
```

### `lua/code-review/ui.lua`

Shared UI helpers for floating windows, preview buffers, confirmation prompts, multiline input, notifications, and highlight setup.

### `lua/code-review/keymaps.lua`

- Define workspace-local mappings.
- Avoid global mappings unless explicitly configured.
- Apply mappings to sidebar and diff buffers.

Suggested workspace-local keymaps:

| Key | Action |
|---|---|
| `<CR>` | Open selected file from sidebar |
| `q` | Close review workspace |
| `r` | Refresh review |
| `]f` | Next changed file |
| `[f` | Previous changed file |
| `]c` | Next review comment |
| `[c` | Previous review comment |
| `a` | Add line comment |
| `A` | Add file comment |
| visual `a` | Add range comment |
| `e` | Edit comment under cursor |
| `d` | Delete comment under cursor |
| `R` | Toggle resolved |
| `E` | Export preview |
| `Y` | Export to clipboard |
| `?` | Show help |

### `lua/code-review/health.lua`

Expose through `:checkhealth code-review`.

- Check Neovim version.
- Check Git availability.
- Check CodeDiff availability.
- Check optional Snacks availability.
- Check storage directory writability.
- Report relevant config.

## Data model

### Session

```lua
{
  schema_version = 1,
  id = "computed-session-id",
  repo = {
    root = "/Users/alex/example",
    name = "example",
  },
  target = {
    kind = "working_tree" | "staged" | "range" | "commit",
    branch = "feature/foo",
    base = "main",
    target = "HEAD",
    created_at_commit = "abc123",
  },
  created_at = "2026-06-26T00:00:00Z",
  updated_at = "2026-06-26T00:00:00Z",
  files = {
    ["lua/foo.lua"] = {
      path = "lua/foo.lua",
      old_path = nil,
      status = "modified" | "added" | "deleted" | "renamed",
      stats = {
        additions = 10,
        deletions = 3,
      },
    },
  },
  comments = {},
  review = {
    summary = nil,
    rounds = {},
  },
}
```

### Comment

```lua
{
  id = "uuid-or-stable-generated-id",
  type = "issue" | "suggestion" | "note" | "question",
  scope = "line" | "range" | "file" | "review",
  body = "The actual review comment.",
  suggestion = nil,
  anchor = {
    scope = "line",
    file = "lua/foo.lua",
    side = "new",
    line_start = 42,
    line_end = 42,
    original_line_start = nil,
    original_line_end = nil,
    hunk_header = "@@ -38,7 +38,9 @@",
    snippet = {
      before = {},
      lines = { "local value = compute()" },
      after = {},
    },
    stale = false,
  },
  resolved = false,
  created_at = "2026-06-26T00:00:00Z",
  updated_at = "2026-06-26T00:00:00Z",
}
```

## External dependency strategy

### CodeDiff

CodeDiff should be the primary diff provider for the MVP.

- Treat CodeDiff as a required runtime dependency for review workspace diff display.
- Do not hard-code CodeDiff calls throughout the codebase.
- Isolate all CodeDiff-specific behavior in `diff.lua`.
- Provide helpful error messaging if CodeDiff is not installed.
- Add `:checkhealth code-review` support for detecting CodeDiff.

MVP fallback:

- No full custom diff UI.
- If CodeDiff is missing, allow session/comment/export commands only where practical, but block opening the diff workspace.

### Snacks

Snacks explorer integration should be optional and deferred unless an implementation spike proves it is the simplest way to render a changed-file tree.

MVP approach:

- Run a short implementation spike before Phase 4 if Snacks is already available in the target config.
- If Snacks cannot trivially show only changed files and route selection to CodeDiff, build the small builtin tree.
- Avoid a provider abstraction in the MVP unless both implementations are actually supported.

Rationale:

- The MVP sidebar requirement is now only a changed-file tree for navigation.
- A builtin tree can be generated directly from `git diff --name-only` paths and is likely very small.
- Snacks explorer remains worth considering if it can easily show only changed files and override selection to open CodeDiff.
- Snacks picker can support custom items, custom formatting, and custom confirm actions, so a future optional Snacks picker sidebar is plausible if explorer is not a fit.

## User commands

### Core workspace commands

- `:CodeReviewOpen` — open current working tree review.
- `:CodeReviewOpenStaged` — open staged changes review.
- `:CodeReviewOpenRange {base} {target}` — open revision range review.
- `:CodeReviewOpenCommit {commit}` — open one commit review.
- `:CodeReviewClose` — close sidebar and diff windows.
- `:CodeReviewRefresh` — refresh changed files and diff state.

### Comment commands

- `:CodeReviewAddComment`
- `:CodeReviewAddFileComment`
- `:CodeReviewEditComment`
- `:CodeReviewDeleteComment`
- `:CodeReviewToggleResolved`
- `:CodeReviewNextComment`
- `:CodeReviewPrevComment`

### Export commands

- `:CodeReviewExportPreview`
- `:CodeReviewExportClipboard`
- `:CodeReviewExport {path}`

### Session commands

- `:CodeReviewSessions`
- `:CodeReviewClear`
- `:CodeReviewHealth`

## Implementation phases

### Phase 1: Plugin skeleton and configuration

Tasks:

- Add standard Lua plugin layout.
- Implement `init.lua`.
- Implement `config.lua`.
- Implement `commands.lua` with placeholder command callbacks.
- Implement `health.lua`.
- Add help doc skeleton under `doc/code-review.nvim.txt`.
- Add README with installation and MVP usage.

Success criteria:

- `require("code-review").setup()` works.
- Commands are registered without errors.
- `:checkhealth code-review` reports Neovim, Git, CodeDiff, and storage status.
- Plugin loads through common plugin managers.

### Phase 2: Git target discovery

Tasks:

- Implement `git.repo_root()`.
- Implement `git.branch()`.
- Implement changed-file discovery for working tree, staged changes, commits, and commit ranges.
- Use PR-style `base...target` semantics for `CodeReviewOpenRange` by default.
- Normalize Git statuses into the internal file model.
- Add basic error handling for non-Git directories.
- Add unit tests for parsing Git output.

Success criteria:

- `:CodeReviewOpen` discovers changed files.
- `:CodeReviewOpenStaged` discovers staged files.
- `:CodeReviewOpenRange main HEAD` discovers files using `main...HEAD` semantics.
- File objects include path, old path for renames, status, and stats where possible.

### Phase 3: Session persistence

Tasks:

- Implement session ID generation.
- Implement session creation for discovered targets.
- Implement JSON serialization and deserialization.
- Implement session load-or-create behavior.
- Implement session list and clear.
- Add schema version field.
- Add tests for save/load/list/clear.

Success criteria:

- Opening the same repo/branch/target reloads previous comments.
- Session files are stored under `stdpath("data")/code-review.nvim/sessions`.
- Invalid or old session files fail gracefully.
- Session saving occurs after comment changes.

### Phase 4: Changed-file tree sidebar

Tasks:

- Implement scratch sidebar buffer.
- Render changed files as a collapsible or expanded tree.
- Implement cursor-to-file mapping.
- Implement select-file behavior.
- Implement sidebar refresh.
- Add buffer-local keymaps.

Success criteria:

- `:CodeReviewOpen` opens a left sidebar.
- Sidebar lists changed files in a tree.
- Pressing `<CR>` selects a file.
- Sidebar can be refreshed without duplicating windows.

### Phase 5: CodeDiff integration

Tasks:

- Research the actual CodeDiff API and lock down wrapper calls in `diff.lua`.
- Implement availability check.
- Implement opening selected file diff.
- Implement closing diff windows.
- Implement refreshing selected file.
- Implement best-effort current cursor anchor extraction.
- Add graceful failure if CodeDiff is unavailable.
- Clearly separate stable public CodeDiff calls from any internal API usage inside `diff.lua`.

Success criteria:

- Selecting a sidebar file opens its diff in CodeDiff when CodeDiff supports the target through public commands or contained internal calls.
- Cursor position in diff can produce a best-effort file/side/line anchor, or returns an explicit unsupported/approximate result.
- Workspace can switch between files.
- Missing CodeDiff produces a useful error.
- Unsupported CodeDiff metadata paths do not crash comment creation; comments fall back to file-level or approximate anchors.

### Phase 6: Comment creation and rendering

Tasks:

- Implement comment object creation.
- Implement type selection.
- Implement line comment creation.
- Implement range comment creation from visual mode where feasible.
- Implement file comment creation.
- Implement edit/delete/resolve actions.
- Render comment markers according to config: `rendering.signs`, `rendering.virtual_text`, and `rendering.floats`.
- Persist session after each mutation.

Success criteria:

- Users can add comments to lines, ranges, and files.
- Users can edit and delete comments.
- Users can resolve and unresolve comments.
- Comments survive Neovim restart.
- Disabling a rendering mode in config prevents that marker type from being created.
- Comments are associated with old/new side where possible.

### Phase 7: Navigation

Tasks:

- Implement next/previous file.
- Implement next/previous comment.
- Implement jump to comment anchor.
- Keep current file in state.
- Add user feedback for boundary cases.

Success criteria:

- `]f` and `[f` move through changed files.
- `]c` and `[c` move through comments.
- Jumping to comments opens the correct file.

### Phase 8: Markdown export

Tasks:

- Implement deterministic Markdown rendering.
- Include target metadata.
- Include comment type definitions.
- Include findings sorted by file and line.
- Include snippets if stored in anchors.
- Implement preview buffer.
- Implement clipboard export.
- Implement file export.

Success criteria:

- `:CodeReviewExportPreview` opens readable Markdown.
- `:CodeReviewExportClipboard` copies Markdown to the configured clipboard.
- Export includes all comments and resolved status.
- Export is stable across repeated runs with unchanged data.
- Output is useful as an AI prompt.

### Phase 9: Polish and MVP documentation

Tasks:

- Improve README installation instructions.
- Document commands and keymaps.
- Document session storage behavior.
- Document limitations.
- Add troubleshooting section.
- Add examples of exported Markdown.
- Add health check guidance.

Success criteria:

- A new user can install and run the MVP from README alone.
- Known limitations are explicit.
- The product matches the MVP described in `docs/PRODUCT.md`.

## Testing and verification approach

### Unit tests

Use a Lua test framework suitable for Neovim plugins, such as `plenary.nvim`.

Prioritize pure modules:

- `anchors.lua`
- `comments.lua`
- `export.lua`
- `git.lua` output parsing
- `sessions.lua`
- `config.lua`

Example command:

```text
nvim --headless -u tests/minimal_init.lua -c "PlenaryBustedDirectory tests/spec { minimal_init = 'tests/minimal_init.lua' }"
```

### Manual verification matrix

Working tree review:

1. Modify two files.
2. Run `:CodeReviewOpen`.
3. Verify sidebar lists both files.
4. Open each file diff.
5. Add line and file comments.
6. Export preview.
7. Restart Neovim.
8. Reopen review and verify comments persist.

Staged review:

1. Stage one changed file.
2. Run `:CodeReviewOpenStaged`.
3. Verify only staged files appear.
4. Add comment.
5. Export.

Range review:

1. Run `:CodeReviewOpenRange main HEAD`.
2. Verify changed files match `git diff --name-only main...HEAD` semantics.
3. Add a range comment.
4. Export.

Missing dependency:

1. Start Neovim without CodeDiff installed.
2. Run `:CodeReviewOpen`.
3. Verify clear error message and no broken windows.

### Health checks

`:checkhealth code-review` should verify:

- Neovim version.
- Git executable.
- Current directory is inside a Git repo when relevant.
- CodeDiff availability.
- Optional Snacks availability.
- Storage directory can be created and written.
- Clipboard availability for export.

### Formatting and linting

Recommended tools:

- `stylua` for formatting.
- `luacheck` or LuaLS diagnostics for static checks.
- Minimal CI later with headless Neovim tests.

## Risks and open questions

### CodeDiff API stability

Risk: CodeDiff APIs may not expose all cursor anchor details needed for old/new side and exact line mapping.

Mitigation: Keep all CodeDiff interaction in `diff.lua`, start with best-effort anchors, and store snippets/hunk headers to make comments useful even if line mapping becomes stale.

### Accurate range anchoring

Risk: Visual selections in diff buffers may not map cleanly to old/new file line ranges.

Mitigation: MVP supports simple line anchors first, adds range support where reliable, and marks uncertain anchors as stale or approximate.

### Stale comments after file changes

Risk: Working tree changes after comments are added can invalidate line numbers.

Mitigation: Store snippets and hunk headers. On refresh, detect changed file diff and mark comments as possibly stale. Defer advanced re-anchoring until post-MVP.

### Sidebar scope creep

Risk: Recreating a full file explorer could distract from review functionality.

Mitigation: Keep the MVP sidebar narrowly scoped to a changed-file tree generated from Git paths. Defer icons, review badges, comment counts, issue markers, and general filesystem browsing.

### Multiline comment editing

Risk: `vim.ui.input()` is poor for multiline comments and suggestions.

Mitigation: Use simple input for the MVP, then add a scratch-buffer editor. Support `suggestion` blocks in the data model from the start.

### Git range semantics

Decision: `:CodeReviewOpenRange base target` should use PR-style `base...target` semantics by default.

Implementation note: keep this explicit in config as `git.range_notation = "triple_dot"` and document it clearly.

### Persistence privacy

Risk: Review comments may contain sensitive code or security findings.

Mitigation: Store only locally under `stdpath("data")`, document the storage path, provide `:CodeReviewClear`, and avoid automatic network integrations. Do not add persistence-disable or auto-clean configuration in the MVP.

## Follow-up dependency findings

### CodeDiff feasibility

Bounded investigation found the relevant CodeDiff repository to be `esmuellert/codediff.nvim`.

Evidence-backed conclusions:

- Public Lua API is mostly setup/navigation-oriented: `setup`, `next_hunk`, `prev_hunk`, `next_file`, and `prev_file`.
- Public command support exists through `:CodeDiff`, including file diff modes based on the current buffer and revisions.
- Opening an arbitrary staged/working-tree file directly, switching to an arbitrary file, refreshing, and cursor-to-old/new line mapping appear to require internal modules such as CodeDiff view/session lifecycle.
- Internal session data stores original/modified buffers and diff results, which should make old/new side and hunk mapping possible, but not through a stable documented API.

MVP impact:

- `diff.lua` must be a hard boundary around CodeDiff.
- First implementation should support best-effort integration and fail clearly when exact anchors are unavailable.
- Inline old-side line anchoring may be unreliable if old lines are rendered virtually rather than cursor-addressable.

### Snacks sidebar feasibility

Bounded investigation found that Snacks picker can render custom items, custom formatting, and custom confirm actions, but Snacks explorer is filesystem-oriented.

Evidence-backed conclusions:

- Snacks explorer is implemented as a picker-backed filesystem explorer, with real tree nodes, directory scanning, git status, diagnostics, and default file-jump behavior.
- Using Snacks explorer for a changed-file-only tree may still require filtering real filesystem nodes and overriding normal file-open behavior.
- The reduced sidebar scope makes Snacks more plausible than before, but not obviously simpler than a small builtin tree built from Git paths.

MVP impact:

- Implement the smallest changed-file tree first, whether builtin or Snacks-backed after an implementation spike.
- Do not include review state, comment counts, issue markers, or review badges in the MVP sidebar.

## MVP trade-offs

### Include in MVP

- Working tree review.
- Staged review.
- Revision range review.
- Changed-file tree sidebar.
- CodeDiff-powered diff display.
- Line comments.
- File comments.
- Basic range comments if reliable.
- Comment types.
- JSON persistence.
- Markdown preview and clipboard export.
- Health checks.

### Defer until after MVP

- Snacks explorer integration.
- Reviewed-file state.
- GitHub/GitLab submission.
- JSON export command.
- Review rounds.
- Live agent feedback queues.
- Suggested edit application.
- Advanced stale-anchor re-mapping.
- Hunk-level reviewed state.
- Plan/artifact review mode.
- Full custom diff fallback.

## Recommended initial development order

1. `config.lua`, `init.lua`, and `commands.lua`.
2. `git.lua` changed-file discovery.
3. `sessions.lua` persistence.
4. `state.lua` active session handling.
5. `sidebar.lua` changed-file tree.
6. `diff.lua` CodeDiff wrapper.
7. `anchors.lua` and `comments.lua`.
8. `export.lua`.
9. `keymaps.lua`, `ui.lua`, and polish.
10. Tests, docs, and health checks.

This order ensures each phase produces something visible and testable without requiring the entire product to be complete.

## Critical files for implementation

- `lua/code-review/init.lua` — public plugin entrypoint and setup API.
- `lua/code-review/workspace.lua` — coordinates sidebar, diff view, state, and review lifecycle.
- `lua/code-review/diff.lua` — encapsulates CodeDiff integration and anchor extraction.
- `lua/code-review/sessions.lua` — handles persisted review session storage.
- `lua/code-review/comments.lua` — owns structured comment creation, mutation, and querying.
