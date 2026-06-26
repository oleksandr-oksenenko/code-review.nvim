#!/usr/bin/env sh
set -eu

cd "$(dirname "$0")/.."

if command -v stylua >/dev/null 2>&1; then
  stylua --check lua plugin
else
  nvim --headless -u NONE +'lua for _, dir in ipairs({ "lua", "plugin" }) do for _, f in ipairs(vim.fn.globpath(dir, "**/*.lua", false, true)) do assert(loadfile(f), f) end end' +qa
fi
