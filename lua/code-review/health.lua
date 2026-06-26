local M = {}

local function health()
  local h = vim.health or {}
  return {
    start = h.start or h.report_start,
    ok = h.ok or h.report_ok,
    warn = h.warn or h.report_warn,
    error = h.error or h.report_error,
    info = h.info or h.report_info,
  }
end

local function call(fn, message)
  if fn then
    fn(message)
  end
end

local function command_exists(name)
  return vim.fn.exists(":" .. name) == 2
end

local function module_available(name)
  local ok = pcall(require, name)
  return ok
end

local function check_storage(dir, h)
  local mkdir_ok = vim.fn.mkdir(dir, "p") == 1 or vim.fn.isdirectory(dir) == 1
  if not mkdir_ok then
    call(h.error, "Storage directory cannot be created: " .. dir)
    return
  end

  local test_file = dir .. "/.healthcheck-" .. tostring(vim.loop.hrtime())
  local write_ok = pcall(vim.fn.writefile, { "ok" }, test_file)
  if write_ok and vim.fn.filereadable(test_file) == 1 then
    vim.fn.delete(test_file)
    call(h.ok, "Storage directory is writable: " .. dir)
  else
    call(h.error, "Storage directory is not writable: " .. dir)
  end
end

function M.check()
  local h = health()
  local cfg = require("code-review.config").get()

  call(h.start, "code-review.nvim")

  if vim.fn.has("nvim-0.9") == 1 then
    call(h.ok, "Neovim version is supported")
  else
    call(h.error, "Neovim 0.9 or newer is required")
  end

  if vim.fn.executable("git") == 1 then
    local version = vim.fn.system({ "git", "--version" }):gsub("%s+$", "")
    call(h.ok, "Git executable found: " .. version)
  else
    call(h.error, "Git executable not found")
  end

  if
    vim.fn.isdirectory(".git") == 1
    or vim.fn.system({ "git", "rev-parse", "--is-inside-work-tree" }):match("true")
  then
    call(h.ok, "Current directory is inside a Git work tree")
  else
    call(h.warn, "Current directory is not inside a Git work tree")
  end

  local diff_available, diff_info = require("code-review.diff").is_available()
  if diff_available then
    call(h.ok, "CodeDiff appears to be available via " .. tostring(diff_info))
  else
    call(h.warn, diff_info)
  end

  if module_available("snacks") then
    call(h.ok, "Optional Snacks integration is available")
  else
    call(h.info, "Optional Snacks integration is not available")
  end

  check_storage(cfg.storage.dir, h)
  call(h.info, "Configured diff provider: " .. cfg.diff.provider)
end

return M
