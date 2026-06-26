# code-review.nvim Product Brief

## Product description

`code-review.nvim` is a Neovim-native code review workspace for reviewing local changes, commits, and AI-agent edits without leaving the editor. It combines a high-quality diff viewer, a review-oriented file sidebar, structured inline comments, and prompt-ready export so a reviewer can inspect code, annotate findings, and hand the review to an AI agent or teammate as actionable feedback.

The plugin is inspired by `review.nvim`, `tuicr`, and `monocle`: PR-style review ergonomics applied to local diffs and agent workflows. The core idea is to make Neovim feel like a focused pull-request review surface: browse changed files, inspect hunks, leave typed comments on exact lines or ranges, and export the full review as a compact Markdown/JSON payload.

## Product goals

- Provide a fast, keyboard-first code review UI inside Neovim.
- Use CodeDiff as the primary diff surface for side-by-side and inline review.
- Offer a left sidebar for changed-file navigation, preferably backed by Snacks explorer when it fits the implementation.
- Support structured comments on lines, ranges, and whole files.
- Export reviews in an AI-friendly prompt format that preserves file paths, line anchors, comment types, snippets, and suggested fixes.
- Persist review sessions so comments survive editor restarts and stay scoped to a branch, commit range, or working tree.

## Reference projects

### review.nvim

`review.nvim` is a Neovim plugin for adding code-review annotations in `codediff.nvim`, with AI-ready Markdown export. It supports reviewing staged or unstaged changes, commits, and revision ranges.

Notable features:

- Typed comments: note, suggestion, issue, and praise.
- Line, range, and file-level comments.
- Gutter signs, line highlights, and virtual-text comment boxes.
- Per-branch or per-revision persistence under Neovim data storage.
- Clipboard Markdown export, preview split, and direct handoff to `sidekick.nvim`.
- Commands for opening reviews, selecting commits, exporting, previewing, listing, clearing, toggling, and closing.

Ideas to adopt:

- Treat AI export as a first-class workflow, not an afterthought.
- Keep comments typed so downstream agents understand severity and intent.
- Make old/new diff-side awareness explicit in both UI and export.
- Scope persisted sessions by branch and revision range.

Source: <https://github.com/georgeguimaraes/review.nvim>

### tuicr

`tuicr` is a terminal code-review TUI with Vim keybindings, GitHub-style diffs, PR-style comments, review tracking, and export to GitHub, GitLab, clipboard, or stdout. It supports local changes, commit ranges, GitHub PRs, GitLab MRs, and multiple VCS backends.

Notable features:

- Continuous scrollable diff review with unified or side-by-side modes.
- Line, range, file, and review-level comments.
- Configurable comment types, including issue, suggestion, note, and praise.
- File and hunk reviewed/unreviewed tracking.
- Clipboard, stdout, GitHub, and GitLab submission paths.
- Agent-facing review CLI for listing sessions and reading or adding comments as JSON.

Ideas to adopt:

- Store review data as structured objects that can power UI, export, and automation.
- Include comment type definitions in AI exports.
- Support multiple output lanes: clipboard, file/stdout-style export, and future forge submission.
- Consider reviewed-state tracking independently from comments as a future enhancement.

Sources: <https://github.com/agavra/tuicr>, <https://tuicr.dev/>

### Monocle

`monocle` is a terminal UI for reviewing AI-agent code as it is written. It provides live diffs, structured feedback, review sessions, agent integrations, and feedback loops that feel like a PR review while the agent is still working.

Notable features:

- Live diff viewer with unified, split, and file modes.
- Tree or flat sidebar, syntax highlighting, intra-line diffs, and responsive layouts.
- Line, range, and file-level comments tagged as issue, suggestion, note, or praise.
- GitHub-style suggestion blocks for proposed edits.
- Review rounds, persisted sessions, reviewed-file state, and snapshots for changed-since-last-review filtering.
- Agent integration through MCP, CLI commands, push notifications, and pull-based feedback queues.
- Plan/artifact review in addition to code diff review.

Ideas to adopt:

- Design for live agent feedback, not only final patch review.
- Track review rounds so follow-up reviews can focus on changes since the last feedback cycle.
- Keep feedback queued and retrievable so no review comments are lost.
- Consider future support for reviewing plans or generated artifacts, not only source files.

Sources: <https://github.com/josephschmitt/monocle>, <https://docs.monocle.dev/>

## Core product concept

`code-review.nvim` should open a review workspace with two primary regions:

1. **Left sidebar**: a tree view of changed files for navigation.
2. **Main diff area**: a CodeDiff-powered diff buffer for the selected file, with inline comment markers and review actions.

From this workspace, reviewers can navigate changed files, inspect hunks, add structured comments, and export the review as an AI prompt. The plugin should feel lightweight enough for everyday local diffs but structured enough for serious review sessions.

## Key features

### Diff review workspace

- Open reviews for working tree changes, staged changes, a commit, or a commit range.
- Use CodeDiff for inline and side-by-side diff display.
- Preserve old-side vs new-side line anchors when adding comments.
- Navigate between files, hunks, and comments with predictable Vim-style mappings.
- Provide commands to open, close, refresh, preview export, and clear review sessions.

### File tree sidebar

- Show changed files in a left sidebar.
- Prefer Snacks explorer integration if it can provide the desired tree UX with minimal custom UI.
- MVP sidebar should stay focused on navigation only: no review state, comment counts, or issue markers.
- Optionally display basic Git status when it falls out naturally from the tree implementation, but do not make it required.
- Support quick file selection and next/previous changed-file navigation.

### Structured comments

- Support comments at these scopes:
  - line
  - range
  - file
  - optional review-level summary
- Support these default comment types:
  - `issue`: a correctness, security, regression, or maintainability problem that should be addressed
  - `suggestion`: an improvement or alternative approach
  - `note`: context, or observation
  - `question`: question that requires an answer, not an action
- Render comments with signs, highlights, virtual text, or floating previews.
- Allow edit, delete, resolve/unresolve, and jump-to-comment actions.

### Review state and persistence

- Persist active review sessions under Neovim data storage.
- Scope sessions by repository, branch, target revision, and base revision.
- Keep enough metadata to refresh diffs and detect stale anchors when files change.
- Optionally support review rounds or snapshots for AI-agent feedback loops.

### AI export

- Export the review as Markdown suitable for pasting into an AI agent.
- Include:
  - review target and base
  - comment type definitions
  - numbered findings
  - file path and line or range anchor
  - old/new side marker when relevant
  - code snippet context when available
  - suggested replacement blocks when provided
- Provide export destinations:
  - clipboard
  - preview buffer
  - file path
  - stdout-style command output where practical
- Keep the export concise and deterministic so agents can parse and act on it.

## Example AI export shape

```markdown
# Code Review Feedback

Target: `feature-branch`
Base: `main`

Comment types:
- issue: must-fix problem
- suggestion: optional improvement
- note: context or question
- question: requires an answer

## Findings

1. [issue] `lua/plugin/init.lua:42`
   The setup function mutates user options in place. Copy the table before applying defaults.

2. [suggestion] `lua/plugin/sidebar.lua:88-96`
   Consider using Snacks explorer events instead of manually rebuilding the tree on every cursor move.

   ```suggestion
   sidebar.refresh({ reason = "git_status_changed" })
   ```
```

## Suggested MVP

1. Open a review for the current working tree or a provided revision range.
2. Show changed files in a simple left sidebar.
3. Show file diffs using CodeDiff.
4. Add, edit, delete, and navigate line/range/file comments.
5. Persist comments for the active repo and branch/range.
6. Export comments to a Markdown prompt in a preview buffer and clipboard.

## Future enhancements

- Snacks explorer-backed tree integration if it is simpler than the builtin changed-file tree.
- Reviewed/unreviewed tracking at file and hunk levels.
- JSON export for agents and scripts.
- Direct handoff integrations for local AI agents.
- Review rounds and changed-since-last-review filtering.
- Suggested edit application.
- GitHub/GitLab submission via `gh` or `glab`.
- Plan or artifact review mode for AI-generated design docs.
