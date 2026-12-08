#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

# Atomically sets or removes a key under [section] in ~/.config/omarchy/shell.toml
# so Quickshell's FileView watcher picks up live typography/bar changes without
# touching unrelated sections (e.g. [font] base-size).

SHELL_TOML="${SHELL_TOML_PATH:-${XDG_CONFIG_HOME:-$HOME/.config}/omarchy/shell.toml}"
LOCK_FILE="${XDG_RUNTIME_DIR:-/tmp}/omarchy-shell-toml.lock"

usage() {
  echo "Usage: shell-toml.sh <set|unset> <section> <key> [value]" >&2
  exit 2
}

[[ $# -ge 3 ]] || usage
action="$1"
section="$2"
key="$3"
value="${4:-}"

[[ $section =~ ^[a-z0-9-]+$ ]] || { echo "Invalid section: $section" >&2; exit 2; }
[[ $key =~ ^[a-z0-9-]+$ ]] || { echo "Invalid key: $key" >&2; exit 2; }

case "$action" in
  set)
    [[ $# -eq 4 && $value =~ ^[a-z0-9._-]+$ ]] || { echo "Invalid value" >&2; exit 2; }
    ;;
  unset)
    [[ $# -eq 3 ]] || usage
    ;;
  *)
    usage
    ;;
esac

mkdir -p "$(dirname "$SHELL_TOML")" "$(dirname "$LOCK_FILE")"
exec 9>"$LOCK_FILE"
flock -w 10 9

tmp="$(mktemp "$(dirname "$SHELL_TOML")/.shell.toml.XXXXXX")"
trap 'rm -f "$tmp"' EXIT

if [[ "$action" == "set" ]]; then
  if [[ ! -s "$SHELL_TOML" ]]; then
    printf '[%s]\n%s = %s\n' "$section" "$key" "$value" >"$tmp"
  else
    awk -v sec="$section" -v k="$key" -v val="$value" '
      function flush_section(    i) {
        while (sec_len > 0 && sec_lines[sec_len] ~ /^[[:space:]]*$/) {
          sec_len--
        }
        for (i = 1; i <= sec_len; i++) {
          print sec_lines[i]
        }
        if (in_target && !inserted) {
          print k " = " val
          inserted = 1
        }
        if (sec_len > 0) {
          had_output = 1
        }
        sec_len = 0
      }
      /^[[:space:]]*\[[^]]+\]([[:space:]]*(#.*)?)?$/ {
        if (seen_header) {
          flush_section()
          print ""
        }
        seen_header = 1
        cur = $0
        sub(/^[[:space:]]*\[/, "", cur)
        sub(/\].*$/, "", cur)
        in_target = (cur == sec)
        sec_lines[++sec_len] = $0
        next
      }
      {
        if (!seen_header) {
          if ($0 ~ /^[[:space:]]*$/ && !had_output) next
          print
          had_output = 1
          next
        }
        if (in_target && $0 ~ "^[[:space:]]*" k "[[:space:]]*=") {
          if (!inserted) {
            sec_lines[++sec_len] = k " = " val
            inserted = 1
          }
          next
        }
        sec_lines[++sec_len] = $0
      }
      END {
        if (seen_header) {
          flush_section()
        }
        if (!inserted) {
          if (had_output) print ""
          print "[" sec "]"
          print k " = " val
        }
      }
    ' "$SHELL_TOML" >"$tmp"
  fi
else
  if [[ ! -f "$SHELL_TOML" ]]; then
    exit 0
  fi
  awk -v sec="$section" -v k="$key" '
    function section_has_entries(    i) {
      for (i = 2; i <= sec_len; i++) {
        if (sec_lines[i] !~ /^[[:space:]]*(#.*)?$/) return 1
      }
      return 0
    }
    function flush_section(    i) {
      if (sec_len == 0) return
      if (in_target && !section_has_entries()) {
        sec_len = 0
        return
      }
      while (sec_len > 0 && sec_lines[sec_len] ~ /^[[:space:]]*$/) {
        sec_len--
      }
      if (sec_len > 0) {
        if (had_output) print ""
        for (i = 1; i <= sec_len; i++) {
          print sec_lines[i]
        }
        had_output = 1
      }
      sec_len = 0
    }
    /^[[:space:]]*\[[^]]+\]([[:space:]]*(#.*)?)?$/ {
      if (seen_header) flush_section()
      seen_header = 1
      cur = $0
      sub(/^[[:space:]]*\[/, "", cur)
      sub(/\].*$/, "", cur)
      in_target = (cur == sec)
      sec_lines[++sec_len] = $0
      next
    }
    {
      if (!seen_header) {
        if ($0 !~ /^[[:space:]]*$/) {
          print
          had_output = 1
        }
        next
      }
      if (in_target && $0 ~ "^[[:space:]]*" k "[[:space:]]*=") {
        next
      }
      sec_lines[++sec_len] = $0
    }
    END {
      if (seen_header) flush_section()
    }
  ' "$SHELL_TOML" >"$tmp"
fi

if [[ -f "$SHELL_TOML" ]]; then
  chmod --reference="$SHELL_TOML" "$tmp" 2>/dev/null || true
fi
mv -f "$tmp" "$SHELL_TOML"
trap - EXIT
