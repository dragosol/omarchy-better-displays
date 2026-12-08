#!/bin/bash

set -euo pipefail

plugin_dir=$(cd "$(dirname "$0")/.." && pwd)
test_root=$(mktemp -d)
trap 'rm -rf "$test_root"' EXIT
export SHELL_TOML_PATH="$test_root/shell.toml" XDG_RUNTIME_DIR="$test_root"
run() { bash "$plugin_dir/shell-toml.sh" "$@"; }

printf '[font]\nbase-size = 14\n' >"$SHELL_TOML_PATH"
run set bar size-horizontal 30
run set bar scale-with-font false
grep -qx 'base-size = 14' "$SHELL_TOML_PATH"
grep -qx 'size-horizontal = 30' "$SHELL_TOML_PATH"

run set bar size-horizontal 32
[[ $(grep -c '^size-horizontal' "$SHELL_TOML_PATH") == 1 ]]
grep -qx 'size-horizontal = 32' "$SHELL_TOML_PATH"

run unset bar size-horizontal
! grep -q '^size-horizontal' "$SHELL_TOML_PATH"
grep -qx 'base-size = 14' "$SHELL_TOML_PATH"

# Values and names are restricted to plain tokens.
! run set bar size-horizontal '30"; rm -rf' 2>/dev/null
! run set 'bar]' key 1 2>/dev/null

echo "shell toml tests passed"
