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
fi

echo "locale tests passed"
