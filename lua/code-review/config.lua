local M = {}

local function default_storage_dir()
  return vim.fn.stdpath("data") .. "/code-review.nvim"
end

M.defaults = {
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
    dir = default_storage_dir(),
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
    range_notation = "triple_dot",
  },
}

M.options = vim.deepcopy(M.defaults)

local function validate_type(name, value, expected)
  if type(value) ~= expected then
    error(string.format("code-review.nvim: %s must be a %s", name, expected), 3)
  end
end

local function validate_options(opts)
  validate_type("options", opts, "table")

  if opts.sidebar ~= nil then
    validate_type("sidebar", opts.sidebar, "table")
    if opts.sidebar.width ~= nil then
      validate_type("sidebar.width", opts.sidebar.width, "number")
    end
    if opts.sidebar.position ~= nil then
      validate_type("sidebar.position", opts.sidebar.position, "string")
      if opts.sidebar.position ~= "left" and opts.sidebar.position ~= "right" then
        error("code-review.nvim: sidebar.position must be 'left' or 'right'", 3)
      end
    end
  end

  if opts.storage ~= nil then
    validate_type("storage", opts.storage, "table")
    if opts.storage.dir ~= nil then
      validate_type("storage.dir", opts.storage.dir, "string")
    end
  end

  if opts.diff ~= nil then
    validate_type("diff", opts.diff, "table")
    if opts.diff.provider ~= nil then
      validate_type("diff.provider", opts.diff.provider, "string")
    end
  end

  if opts.keymaps ~= nil then
    validate_type("keymaps", opts.keymaps, "table")
    if opts.keymaps.enabled ~= nil then
      validate_type("keymaps.enabled", opts.keymaps.enabled, "boolean")
    end
  end

  if opts.comments ~= nil then
    validate_type("comments", opts.comments, "table")
    if opts.comments.types ~= nil then
      validate_type("comments.types", opts.comments.types, "table")
    end
    if opts.comments.default_type ~= nil then
      validate_type("comments.default_type", opts.comments.default_type, "string")
    end
  end

  if opts.rendering ~= nil then
    validate_type("rendering", opts.rendering, "table")
    for _, key in ipairs({ "signs", "virtual_text", "floats" }) do
      if opts.rendering[key] ~= nil then
        validate_type("rendering." .. key, opts.rendering[key], "boolean")
      end
    end
  end

  if opts.export ~= nil then
    validate_type("export", opts.export, "table")
    if opts.export.context_lines ~= nil then
      validate_type("export.context_lines", opts.export.context_lines, "number")
    end
  end

  if opts.git ~= nil then
    validate_type("git", opts.git, "table")
    if opts.git.range_notation ~= nil then
      validate_type("git.range_notation", opts.git.range_notation, "string")
      if opts.git.range_notation ~= "triple_dot" and opts.git.range_notation ~= "double_dot" then
        error("code-review.nvim: git.range_notation must be 'triple_dot' or 'double_dot'", 3)
      end
    end
  end
end

function M.setup(opts)
  opts = opts or {}
  validate_options(opts)

  local defaults = vim.deepcopy(M.defaults)
  defaults.storage.dir = default_storage_dir()
  M.options = vim.tbl_deep_extend("force", defaults, opts)

  return M.options
end

function M.get()
  return M.options
end

return M
