#!/bin/bash

set -euo pipefail

plugin_dir=$(cd "$(dirname "$0")/.." && pwd)

# Entry scripts pin the collation order before any name check runs.
for script in apply-layout.sh state.sh; do
  grep -q '^export LC_COLLATE=C$' "$plugin_dir/$script"
done

# Under a Turkish locale [A-Za-z] leaves out "i"/"I"; with LC_COLLATE=C the
# usual connector names validate again. Skipped when the locale is missing.
if locale -a 2>/dev/null | grep -qi '^tr_TR\.utf-\?8$'; then
  env -u LC_ALL -u BASH_ENV LANG=tr_TR.UTF-8 bash -c '
    export LC_COLLATE=C
    for name in HDMI-A-1 eDP-1 DP-3 profile-ev; do
      [[ $name =~ ^[A-Za-z0-9._-]+$ ]] || { echo "rejected $name" >&2; exit 1; }
    done'

  # The real entry script, with the locale in LANG and in LC_ALL (which
  # overrides LC_COLLATE). An id containing "i" must pass validation (exit 2
  # means rejected; 1 means it passed and the profile simply does not exist).
  test_root=$(mktemp -d)
  trap 'rm -rf "$test_root"' EXIT
  for setting in LANG=tr_TR.UTF-8 LC_ALL=tr_TR.UTF-8; do
    status=0
    env -u LC_ALL -u LANG -u BASH_ENV "$setting" \
      XDG_CONFIG_HOME="$test_root/config" \
      XDG_STATE_HOME="$test_root/state" \
      XDG_RUNTIME_DIR="$test_root/runtime" \
      bash "$plugin_dir/apply-layout.sh" profile-action select office-i \
      >/dev/null 2>&1 || status=$?
    [[ $status -ne 2 ]] || { echo "$setting rejected a valid profile id" >&2; exit 1; }
  done

  # Only collation changes: the other categories keep the LC_ALL locale.
  env -u LANG -u BASH_ENV LC_ALL=tr_TR.UTF-8 bash -c '
    eval "$(sed -n "/^if \[\[ -n \${LC_ALL:-} \]\]; then/,/^export LC_COLLATE=C$/p" "$1")"
    [[ -z ${LC_ALL:-} && $LC_COLLATE == C && $LC_CTYPE == tr_TR.UTF-8 \
      && $LC_MESSAGES == tr_TR.UTF-8 && $LC_NUMERIC == tr_TR.UTF-8 ]]
  ' _ "$plugin_dir/state.sh" || { echo "LC_ALL was not split into categories" >&2; exit 1; }
fi

echo "locale tests passed"
