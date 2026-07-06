#!/usr/bin/env sh
set -eu

cd "$(dirname "$0")/.."

for test_file in tests/spec/*_spec.lua; do
  printf 'Running %s\n' "$test_file"
  nvim --headless -u NONE -l "$test_file"
done
