#!/bin/bash

set -euo pipefail
# Character ranges such as [A-Za-z] follow the collation order, which in
# some locales (Turkish: tr_TR) leaves out letters like "i" and "I", so names
# such as HDMI-A-1 failed validation. Name checks use the C order. LC_ALL
# overrides LC_COLLATE, so its value moves to the individual categories first:
# everything else stays in the user's locale.
if [[ -n ${LC_ALL:-} ]]; then
  for category in LC_CTYPE LC_NUMERIC LC_TIME LC_MONETARY LC_MESSAGES LC_PAPER \
    LC_NAME LC_ADDRESS LC_TELEPHONE LC_MEASUREMENT LC_IDENTIFICATION; do
    export "$category=$LC_ALL"
  done
  unset LC_ALL category
fi
export LC_COLLATE=C

runtime_base="${XDG_RUNTIME_DIR:-/tmp}"
runtime_root="$runtime_base/omarchy-displays"
state_root="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy/displays"
layout_file="$state_root/layout.json"
script_path=$(readlink -f "$0")
script_dir=$(cd "$(dirname "$0")" && pwd)
# Every wait for the shared restore lock is finite: a stuck holder fails the
# waiter instead of hanging it.
lock_wait="${LAYOUT_LOCK_WAIT:-30}"
[[ $lock_wait =~ ^[1-9][0-9]{0,2}$ ]] || lock_wait=30
take_lock() {
  flock -x -w "$lock_wait" 9 || {
    echo "Displays are busy with another change; try again" >&2
    exit 75
  }
}
source "$script_dir/monitor-snapshot-lib.sh"
source "$script_dir/profile-store-lib.sh"

plugin_t() {
  local key="$1" fallback="$2" arg1="${3-}"
  local lang_file="${OMARCHY_LANGUAGE_FILE:-${XDG_CONFIG_HOME:-$HOME/.config}/omarchy/language}"
  local lang="en" base="" val="" f=""
  if [[ -r $lang_file ]]; then
    IFS= read -r lang <"$lang_file" || true
    lang="${lang#"${lang%%[![:space:]]*}"}"
    lang="${lang%"${lang##*[![:space:]]}"}"
    [[ $lang =~ ^[a-z]{2,3}(-[A-Za-z]{2})?$ ]] || lang="en"
  fi
  base="${lang%%-*}"
  for f in "$script_dir/i18n/$lang.json" "$script_dir/i18n/$base.json" "$script_dir/i18n/en.json"; do
    [[ -r $f ]] || continue
    val=$(jq -r --arg k "$key" '.[$k] | select(type == "string" and length > 0)' "$f" 2>/dev/null) || val=""
    [[ -n $val ]] && break
  done
  [[ -n $val ]] || val="$fallback"
  if [[ $# -ge 3 ]]; then
    local out=""
    while [[ $val == *"%1"* ]]; do
      out+="${val%%"%1"*}$arg1"
      val="${val#*"%1"}"
    done
    val="$out$val"
  fi
  printf '%s' "$val"
}

validate_id() {
  [[ ${1:-} =~ ^[A-Za-z0-9._-]+$ ]]
}

prepare_runtime_root() {
  local mode

  umask 077
  if [[ ! -d $runtime_base || -L $runtime_base ]]; then
    echo "Runtime base is not a trusted directory" >&2
    return 1
  fi

  # XDG_RUNTIME_DIR is specified as a private, user-owned directory. Enforce
  # that contract because it is the parent trust boundary for restore locks
  # and preview transactions. /tmp is the deliberate compatibility fallback;
  # its child is validated independently below.
  if [[ -n ${XDG_RUNTIME_DIR:-} ]]; then
    [[ -O $runtime_base ]] || {
      echo "Runtime base is not owned by the current user" >&2
      return 1
    }
    mode=$(stat -c '%a' -- "$runtime_base") || return 1
    (( (8#$mode & 077) == 0 )) || {
      echo "Runtime base is accessible by other users" >&2
      return 1
    }
  fi

  if [[ -L $runtime_root ]]; then
    echo "Runtime directory must not be a symbolic link" >&2
    return 1
  elif [[ -e $runtime_root ]]; then
    [[ -d $runtime_root && -O $runtime_root ]] || {
      echo "Runtime directory is not owned by the current user" >&2
      return 1
    }
  else
    mkdir -m 700 -- "$runtime_root" || return 1
  fi

  chmod 700 -- "$runtime_root"
}

validate_payload() {
  jq -e '
    . as $payload |
    type == "array" and length > 0 and
    any(.[]; .enabled != false) and
    all(.[ ];
      (.name | type == "string" and test("^[A-Za-z0-9._:-]+$")) and
      ((.enabled // true) | type == "boolean") and
      ((.mirrorOf // "") | type == "string" and test("^[A-Za-z0-9._:-]*$")) and
      (if .enabled == false then true else
        (.x | type == "number" and floor == . and . >= -100000 and . <= 100000) and
        (.y | type == "number" and floor == . and . >= -100000 and . <= 100000) and
        (.width | type == "number" and floor == . and . > 0 and . <= 32768) and
        (.height | type == "number" and floor == . and . > 0 and . <= 32768) and
        (.refreshRate | type == "number" and . > 0 and . <= 1000) and
        (.scale | type == "number" and . >= 0.5 and . <= 4) and
        ((.transform // 0) | type == "number" and floor == . and . >= 0 and . <= 7)
      end)
    ) and
    all($payload[];
      ((.mirrorOf // "") == "") or
      (. as $target | any($payload[];
        .name != $target.name and .name == $target.mirrorOf and .enabled != false)))
  ' >/dev/null <<<"$1"
}

validate_workspace_payload() {
  jq -e '
    type == "object" and
    all(to_entries[];
      (.key | test("^([1-9]|10)$")) and
      (.value | type == "string" and test("^[A-Za-z0-9._:-]+$"))
    )
  ' >/dev/null <<<"$1"
}

apply_payload() {
  local payload="$1"
  local lua_code="" mirror_code=""
  local statement name x y width height refresh scale transform mirror error
  local live_monitors mode_spec modeline
  live_monitors=$(hyprctl monitors all -j 2>/dev/null) || live_monitors='[]'

  while IFS= read -r name; do
    statement="hl.monitor({ output = \"$name\", disabled = true })"
    [[ -z $lua_code ]] || lua_code+="; "
    lua_code+="$statement"
  done < <(jq -r '.[] | select(.enabled == false) | .name' <<<"$payload")

  while IFS=$'\t' read -r name x y width height refresh scale transform mirror; do
    mode_spec="${width}x${height}@${refresh}"
    # A mode Hyprland does not advertise but the monitor's EDID describes is
    # applied as that exact EDID modeline instead of being silently replaced.
    if ! jq -e --arg name "$name" --argjson w "$width" --argjson h "$height" --argjson r "$refresh" '
        any(.[] | select(.name == $name) | (.availableModes // [])[]
          | capture("^(?<w>[0-9]+)x(?<h>[0-9]+)@(?<r>[0-9]+(\\.[0-9]+)?)");
          (.w | tonumber) == $w and (.h | tonumber) == $h
          and (((.r | tonumber) - $r) | fabs) <= 0.05)' >/dev/null <<<"$live_monitors"; then
      modeline=$(edid_modeline_for "$(edid_display_info "$name")" "$width" "$height" "$refresh")
      [[ -z $modeline ]] || mode_spec=$modeline
    fi
    statement="hl.monitor({ output = \"$name\", disabled = false, mode = \"${mode_spec}\", position = \"${x}x${y}\", scale = ${scale}, transform = ${transform}"
    # Runtime monitor updates are patch-like: omitting mirror preserves an
    # existing relationship. Always send the empty value when unmirroring.
    statement+=", mirror = \"${mirror:-}\""
    statement+=" })"
    if [[ -n ${mirror:-} ]]; then
      [[ -z $mirror_code ]] || mirror_code+="; "
      mirror_code+="$statement"
    else
      [[ -z $lua_code ]] || lua_code+="; "
      lua_code+="$statement"
    fi
  done < <(jq -r '.[] | select(.enabled != false)
                   | [.name, .x, .y, .width, .height, .refreshRate, .scale,
                      (.transform // 0), (.mirrorOf // "")] | @tsv' <<<"$payload")

  # Hyprland must enumerate a mirror source before resolving followers to it.
  # Apply ordinary/source outputs first, then mirrored outputs in a second
  # compositor transaction. Non-mirrored layouts retain their single eval.
  for lua_code in "$lua_code" "$mirror_code"; do
    [[ -n $lua_code ]] || continue
    # hyprctl eval prints Lua errors on stdout, so keep both streams.
    if ! error=$(hyprctl eval "$lua_code" 2>&1); then
      jq -cn --arg detail "$error" \
        '[{code: "compositor-rejected", output: "", detail: $detail}]' >&2
      return 1
    fi
  done
}

# Workspace rules only say where a workspace opens. They are never persistent:
# a persistent rule keeps an empty workspace alive forever, stuck on the bar,
# and the explicit false also clears one an older version left at runtime.
apply_workspace_payload() {
  local workspaces="$1"
  local lua_code=""
  local statement workspace monitor is_default error
  declare -A default_written=()
  omarchy_per_monitor_workspaces && return 0

  while IFS=$'\t' read -r workspace monitor; do
    [[ -n $workspace && -n $monitor ]] || continue
    is_default=false
    if [[ -z ${default_written[$monitor]:-} ]]; then
      is_default=true
      default_written[$monitor]=1
    fi
    statement="hl.workspace_rule({ workspace = \"$workspace\", monitor = \"$monitor\", default = $is_default, persistent = false })"
    [[ -z $lua_code ]] || lua_code+="; "
    lua_code+="$statement"
  done < <(jq -r 'to_entries | sort_by(.key | tonumber) | .[] | [.key, .value] | @tsv' <<<"$workspaces")

  [[ -z $lua_code ]] && return 0
  # hyprctl eval prints Lua errors on stdout, so keep both streams.
  if ! error=$(hyprctl eval "$lua_code" 2>&1); then
    jq -cn --arg detail "$error" \
      '[{code: "workspace-rejected", output: "", detail: $detail}]' >&2
    return 1
  fi
}

current_connected_names() {
  monitor_snapshot | jq -c '[.topology[].name] | sort'
}

# Validate a proposed payload against a fresh snapshot. Prints a reasons
# array; returns non-zero when any reason is fatal for the proposal.
validate_proposal() {
  local payload="$1" snapshot="$2" reasons
  reasons=$(jq -cn --argjson payload "$payload" --argjson snapshot "$snapshot" '
    # The mode an output is running counts as available even when it is not
    # advertised: a headless output (Sidecar, VNC) advertises only 1920x1080
    # but runs at whatever size its creator set, and keeping it must not fail.
    def modes($m): [(($m.modes // []) + [$m.mode // empty])[]
      | match("^(?<w>[0-9]+)x(?<h>[0-9]+)@(?<r>[0-9]+(\\.[0-9]+)?)(Hz)?$")
      | {width: (.captures[0].string | tonumber), height: (.captures[1].string | tonumber),
         refreshRate: (.captures[2].string | tonumber)}];
    ($snapshot.topology | map({key: .name, value: .}) | from_entries) as $by_name
    | [$payload[] | . as $p | $by_name[$p.name] as $conn
        | if $conn == null then
            {code: "missing-output", output: $p.name,
             detail: "output is not currently present"}
          elif ($p.enabled != false) then
            (modes($conn) | map(select(.width == $p.width and .height == $p.height
              and ((.refreshRate - $p.refreshRate) | fabs) <= 0.05))) as $match
            | if ($match | length) == 0 then
                {code: "mode-unavailable", output: $p.name,
                 detail: "\($p.width)x\($p.height)@\($p.refreshRate) is not advertised by this output"}
              else empty end
          else empty end]
  ')
  [[ $(jq 'length' <<<"$reasons") -eq 0 ]] && return 0 || {
    printf '%s\n' "$reasons" >&2
    return 1
  }
}

# Compare a proposal with the actual re-enumerated topology. Prints a JSON
# object {payload: confirmed-payload, reasons: [...]} on stdout.
reconcile_actual() {
  local payload="$1" snapshot="$2" previous="${3:-[]}"
  jq -cn --argjson payload "$payload" --argjson snapshot "$snapshot" \
    --argjson previous "$previous" '
    ($snapshot.topology | map({key: .name, value: .}) | from_entries) as $by_name
    | ($previous | map({key: .name, value: .}) | from_entries) as $by_previous
    | [$payload[] | . as $p
        | if ($p.enabled == false) then
            {record: (($by_previous[$p.name] // {}) + $p + {enabled: false}), reasons: []}
          else ($by_name[$p.name] // null) as $a
          | if $a == null then
              {record: null, reasons: [{code: "output-lost", output: $p.name,
                detail: "output disappeared after applying"}]}
            elif ($a.enabled == false) then
              {record: null, reasons: [{code: "output-disabled", output: $p.name,
                detail: "compositor disabled the output after applying"}]}
            else
              (($a.mode // "") | match("^(?<w>[0-9]+)x(?<h>[0-9]+)@(?<r>[0-9]+(\\.[0-9]+)?)$")) as $mode
              | {width: ($mode.captures[0].string | tonumber),
                 height: ($mode.captures[1].string | tonumber),
                 refreshRate: ($mode.captures[2].string | tonumber)} as $mode
              | ($a.mirrorOf // "") as $mirror
              | ($p + {x: ($a.x // $p.x), y: ($a.y // $p.y),
                  width: $mode.width, height: $mode.height,
                  refreshRate: $mode.refreshRate, scale: ($a.scale // $p.scale),
                  transform: ($a.transform // $p.transform)}) as $record
              | (if $mirror != ($p.mirrorOf // "")
                 then $record + {mirrorOf: (if $mirror == "" then null else $mirror end)}
                 else $record end) as $record
              | {
                  record: $record,
                  reasons: (
                    [$record
                      | if .width != $p.width or .height != $p.height
                          or ((.refreshRate - $p.refreshRate) | fabs) > 0.05
                        then {code: "mode-adjusted", output: $p.name,
                          detail: "applied \($record.width)x\($record.height)@\($record.refreshRate) instead of \($p.width)x\($p.height)@\($p.refreshRate)"} else empty end,
                        if .x != $p.x or .y != $p.y
                        then {code: "position-adjusted", output: $p.name,
                          detail: "placed at \($record.x),\($record.y) instead of \($p.x),\($p.y)"} else empty end,
                        if ((.scale - $p.scale) | fabs) > 0.005
                        then {code: "scale-adjusted", output: $p.name,
                          detail: "scale \($record.scale) instead of \($p.scale)"} else empty end,
                        if $mirror != ($p.mirrorOf // "")
                        then {code: "mirror-adjusted", output: $p.name,
                          detail: "mirroring \($mirror)"} else empty end])
                }
            end
        end]
    | {payload: [.[].record | select(. != null)],
       reasons: [.[].reasons[]]}
  '
}

# Return success when a persisted monitor payload already describes the live
# compositor topology. Restore can then refresh workspace ownership without
# forcing another DRM modeset for every per-screen bar widget instance.
topology_matches_snapshot() {
  local payload="$1" snapshot="$2"
  jq -en --argjson payload "$payload" --argjson snapshot "$snapshot" '
    def parsed_mode($value):
      $value
      | capture("^(?<width>[0-9]+)x(?<height>[0-9]+)@(?<refresh>[0-9]+(\\.[0-9]+)?)$")
      | {width: (.width | tonumber), height: (.height | tonumber),
         refreshRate: (.refresh | tonumber)};
    def topology_record_matches($saved; $actual):
      if $actual == null then false
      elif $saved.enabled == false then $actual.enabled == false
      elif $actual.enabled != true then false
      else parsed_mode($actual.mode // "") as $mode
        | $mode.width == $saved.width
        and $mode.height == $saved.height
        and (($mode.refreshRate - $saved.refreshRate) | fabs) <= 0.05
        and $actual.x == $saved.x
        and $actual.y == $saved.y
        and ((($actual.scale // 1) - $saved.scale) | fabs) <= 0.005
        and ($actual.transform // 0) == ($saved.transform // 0)
        and ($actual.mirrorOf // "") == ($saved.mirrorOf // "")
      end;
    ($snapshot.topology | map({key: .name, value: .}) | from_entries) as $live
    | ([$payload[].name] | sort) == ([$snapshot.topology[].name] | sort)
    and ([$payload[] | . as $saved
      | topology_record_matches($saved; $live[$saved.name])] | all)
  ' >/dev/null
}

# Mirror relationships are special: Hyprland can accept a monitor rule before
# its source is resolvable and then report the follower as unmirrored. Never
# present that partial result as a successful preview.
mirror_topology_matches_snapshot() {
  local payload="$1" snapshot="$2"
  jq -en --argjson payload "$payload" --argjson snapshot "$snapshot" '
    ($snapshot.topology | map({key: .name, value: .}) | from_entries) as $live
    | all($payload[];
        if .enabled == false then true
        else (($live[.name].mirrorOf // "") == (.mirrorOf // "")) end)
  ' >/dev/null
}

# Lua monitor rules are scheduled and applied on a later compositor render
# pass. `hyprctl eval` returning success therefore does not mean a mirror was
# already created or removed. Wait for the observable relationship before a
# transaction is accepted or its restore guard is released.
wait_for_mirror_topology() {
  local payload="$1" snapshot="" attempt
  local attempts="${LAYOUT_SETTLE_ATTEMPTS:-40}"
  [[ $attempts =~ ^[1-9][0-9]*$ && $attempts -le 100 ]] || attempts=40

  for ((attempt = 0; attempt < attempts; attempt++)); do
    if snapshot=$(monitor_snapshot 2>/dev/null) \
        && mirror_topology_matches_snapshot "$payload" "$snapshot"; then
      printf '%s\n' "$snapshot"
      return 0
    fi
    (( attempt + 1 == attempts )) || sleep 0.05
  done

  [[ -z $snapshot ]] || printf '%s\n' "$snapshot"
  return 1
}

apply_payload_settled() {
  local payload="$1"
  apply_payload "$payload" || return 1
  wait_for_mirror_topology "$payload" >/dev/null
}

# Build the safest available form of a transaction's before-topology after a
# hardware change. Settings are restored only when the same connector still
# advertises the prior mode. New, moved, or mode-changed outputs retain their
# freshly enumerated compositor state. If those choices would disable every
# output, the current usable topology wins.
recovery_payload_for_snapshot() {
  local previous="$1" snapshot="$2"
  jq -cn --argjson previous "$previous" --argjson snapshot "$snapshot" '
    def parsedMode($mode):
      ($mode | match("^(?<w>[0-9]+)x(?<h>[0-9]+)@(?<r>[0-9]+(\\.[0-9]+)?)(Hz)?$")) as $m
      | {width: ($m.captures[0].string | tonumber),
         height: ($m.captures[1].string | tonumber),
         refreshRate: ($m.captures[2].string | tonumber)};
    def actual($entry):
      if $entry.enabled == false or $entry.mode == null then
        {name: $entry.name, enabled: false}
      else (parsedMode($entry.mode)) as $mode
        | {name: $entry.name, x: ($entry.x // 0), y: ($entry.y // 0),
           width: $mode.width, height: $mode.height,
           refreshRate: $mode.refreshRate, scale: ($entry.scale // 1),
           transform: ($entry.transform // 0), mirrorOf: ($entry.mirrorOf // null)}
      end;
    def supports($prior; $entry):
      [($entry.modes // [])[] | parsedMode(.)
        | select(.width == $prior.width and .height == $prior.height
          and ((.refreshRate - $prior.refreshRate) | fabs) <= 0.05)] | length > 0;

    ($previous | map({key: .name, value: .}) | from_entries) as $before
    | ($snapshot.topology | map(actual(.))) as $actual
    | ($snapshot.topology | map(. as $live | ($before[$live.name] // null) as $prior
        | if $prior == null then actual($live)
          elif $prior.enabled == false then {name: $live.name, enabled: false}
          elif supports($prior; $live) then $prior
          else actual($live) end)) as $recovery
    | if any($recovery[]; .enabled != false) then $recovery else $actual end
  '
}

persist_state() {
  local payload="$1"
  local workspaces="${2:-}"
  local choice="${3:-auto}" source_profile_id="${4:-}"
  local anchor="${5:-}"
  local variant="${6:-}"
  local snapshot names identities store status profile_id profile_name now
  [[ -n $workspaces ]] || workspaces='{}'
  [[ $choice =~ ^(auto|update-profile|fork-profile)$ ]] || return 2
  [[ -z $anchor || $anchor =~ ^[A-Za-z0-9._:-]+$ ]] || return 2
  [[ -z $variant || $variant =~ ^(internal|external|extend|duplicate)$ ]] || return 2
  if [[ $choice != auto ]]; then
    validate_id "$source_profile_id" || return 2
  fi

  snapshot=$(monitor_snapshot) || return 1
  names=$(jq -c '[.topology[].name] | sort' <<<"$snapshot")
  identities=$(profile_store_identities "$snapshot") || return 1

  if profile_store_load; then
    store=$(<"$(profile_store_file)")
  else
    store=$(profile_store_empty)
  fi
  now=$(profile_store_iso_now)

  if [[ $choice != auto ]] && ! jq -e --arg id "$source_profile_id" \
      'any(.profiles[]; .id == $id)' <<<"$store" >/dev/null; then
    echo "Selected source profile does not exist" >&2
    return 2
  fi

  status=$(profile_store_status "$store" "$snapshot") || return 1
  if [[ $choice == update-profile ]]; then
    profile_id=$source_profile_id
  elif [[ $choice == fork-profile ]]; then
    profile_id=""
    profile_name=$(jq -r --arg id "$source_profile_id" \
      '.profiles[] | select(.id == $id) | .name + " (moved)"' <<<"$store")
  else
    # A weak match is complete (every display maps 1:1 on the same connector)
    # and was confirmed on screen, so it updates that profile and re-anchors
    # its identities instead of forking a new one on every EDID/serial churn.
    profile_id=$(jq -r 'select(.status == "exact" or .status == "weak") | .profileId' <<<"$status")
  fi
  if [[ -n $profile_id ]]; then
    store=$(jq -c --arg id "$profile_id" --argjson monitors "$payload" \
      --argjson workspaces "$workspaces" --argjson names "$names" \
      --argjson identities "$identities" --arg anchor "$anchor" \
      --arg variant "$variant" --arg now "$now" \
      '(.profiles | map(if .id == $id then . as $profile
         | . + {connectedSet: $names,
                   topology: {monitors: $monitors, workspaces: $workspaces, anchor: $anchor,
                     variants: (if $variant == "" then ($profile.topology.variants // {})
                       else ($profile.topology.variants // {}) + {($variant): {
                         monitors: $monitors, workspaces: $workspaces, anchor: $anchor}}
                       end)},
                   matchPolicy: {identities: $identities},
                   updatedAt: $now} else . end))
        as $profiles
        | . + {profiles: $profiles, activeProfileId: $id}' <<<"$store")
  else
    profile_id="layout-$(date +%s%N)"
    [[ -n ${profile_name:-} ]] || profile_name=$(plugin_t "profile.defaultName" "Current displays")
    store=$(jq -c --arg id "$profile_id" --argjson monitors "$payload" \
      --argjson workspaces "$workspaces" --argjson names "$names" \
      --argjson identities "$identities" --arg name "$profile_name" --arg anchor "$anchor" \
      --arg variant "$variant" --arg now "$now" \
      '. + {profiles: (.profiles + [{
        id: $id,
        name: $name,
        connectedSet: $names,
        topology: { monitors: $monitors, workspaces: $workspaces, anchor: $anchor,
          variants: (if $variant == "" then {} else {($variant): {
            monitors: $monitors, workspaces: $workspaces, anchor: $anchor}} end) },
        matchPolicy: {identities: $identities},
        createdAt: $now,
        updatedAt: $now
      }]), activeProfileId: $id}' <<<"$store")
  fi

  profile_store_save "$store"
  # The v1 backup has now been superseded by a confirmed v2 profile.
  rm -f "$layout_file"
  sync_hyprland_rules "$payload" "$workspaces"
}

apply_profile_topology() {
  local profile="$1" snapshot="${2:-}"
  local monitors workspaces
  monitors=$(jq -c '.topology.monitors' <<<"$profile")
  workspaces=$(jq -c '.topology.workspaces // {}' <<<"$profile")
  validate_payload "$monitors" && validate_workspace_payload "$workspaces" || {
    echo "Invalid saved display profile" >&2
    return 2
  }
  if [[ -z $snapshot ]] || ! topology_matches_snapshot "$monitors" "$snapshot"; then
    apply_payload_settled "$monitors"
  fi
  apply_workspace_payload "$workspaces"
}

# Kept layouts are also written as Hyprland rules to a file Omarchy loads after
# the user's monitors.lua on every config load. Hyprland re-applies its config
# monitor rules on a reload and on some runtime rule changes (switching a
# workspace between dwindle and scrolling does it); without this file every
# such event resets the displays to monitors.lua and blanks them twice. The
# file is generated only from validated connector names, plain-text monitor
# descriptions and numbers, never from free-form EDID text.
hyprland_rules_file() {
  printf '%s\n' "${XDG_STATE_HOME:-$HOME/.local/state}/omarchy/toggles/hypr/displays-remembered.lua"
}

# Omarchy keeps the internal panel's scale in the omarchy_monitor_scale knob of
# monitors.lua. Its own scale tool (omarchy-hyprland-monitor-scaling) rewrites
# that knob on every change, and omarchy-hyprland-monitor-clamshell reads it back
# on every idle-wake and forces the panel to it. A scale kept only in the rules
# file above is therefore reset to the stale knob on the next wake, then restored
# by us seconds later: a visible flap, and a shell rebuild, on every wake.
# Mirror Omarchy's tool exactly (same two knobs, same guard, so a hand-written
# monitors.lua is never touched), resolving the internal panel the same way
# clamshell does, and write only on a change: every write under the Hyprland
# config dir reloads it.
sync_omarchy_scale_knob() {
  local payload="$1" monitor_lua internal scale gdk
  monitor_lua="${XDG_CONFIG_HOME:-$HOME/.config}/hypr/monitors.lua"
  [[ -f $monitor_lua ]] || return 0
  grep -q '^local omarchy_monitor_scale = ' "$monitor_lua" || return 0
  command -v omarchy-hyprland-monitor-laptop >/dev/null 2>&1 || return 0
  internal=$(omarchy-hyprland-monitor-laptop 2>/dev/null)
  [[ $internal =~ ^[A-Za-z0-9._-]+$ ]] || return 0
  scale=$(jq -r --arg n "$internal" '.[] | select(.name == $n and .enabled != false) | .scale' <<<"$payload" 2>/dev/null | head -1)
  [[ $scale =~ ^[0-9]+([.][0-9]+)?$ ]] || return 0
  gdk=$(awk -v s="$scale" 'BEGIN { g = int(s + 0.5); printf "%d", (g < 1 ? 1 : g) }')
  grep -qx "local omarchy_monitor_scale = $scale" "$monitor_lua" &&
    grep -qx "local omarchy_gdk_scale = $gdk" "$monitor_lua" && return 0
  sed -i -E \
    -e "s|^local omarchy_monitor_scale = .*|local omarchy_monitor_scale = ${scale}|" \
    -e "s|^local omarchy_gdk_scale = .*|local omarchy_gdk_scale = ${gdk}|" \
    "$monitor_lua"
}

# Versions before 1.1.4 wrote persistent workspace rules, and those stay in the
# running Hyprland after the file stops naming them. With per-monitor
# workspaces they pin empty workspaces to the bar, so the ones this plugin
# wrote (read back from its own file, never the user's rules) are released.
release_remembered_workspaces() {
  local file="$1" lua_code=""
  [[ -f $file ]] || return 0
  lua_code=$(grep -E '^hl\.workspace_rule\(\{ workspace = "([1-9]|10)", monitor = "[A-Za-z0-9 ._()+:-]+", default = (true|false), persistent = true \}\)$' "$file" \
    | sed 's/persistent = true })$/persistent = false })/' | paste -sd ';' -) || return 0
  [[ -z $lua_code ]] || timeout -k 1 5 hyprctl eval "$lua_code" >/dev/null 2>&1 || true
}

sync_hyprland_rules() {
  local payload="$1" workspaces="${2:-}" live file dir stage lines modeline name width height refresh
  [[ ${DISPLAYS_HYPRLAND_RULES:-1} == 1 ]] || return 0
  [[ -n $workspaces ]] || workspaces='{}'
  omarchy_per_monitor_workspaces && workspaces='{}'
  validate_payload "$payload" && validate_workspace_payload "$workspaces" || return 0
  live=$(hyprctl monitors all -j 2>/dev/null) || live='[]'

  # Modes Hyprland does not advertise are written as the EDID modeline.
  local modelines='{}'
  while IFS=$'\t' read -r name width height refresh; do
    [[ -n $name ]] || continue
    if ! jq -e --arg name "$name" --argjson w "$width" --argjson h "$height" --argjson r "$refresh" '
        any(.[] | select(.name == $name) | (.availableModes // [])[]
          | capture("^(?<w>[0-9]+)x(?<h>[0-9]+)@(?<r>[0-9]+(\\.[0-9]+)?)");
          (.w | tonumber) == $w and (.h | tonumber) == $h
          and (((.r | tonumber) - $r) | fabs) <= 0.05)' >/dev/null <<<"$live"; then
      modeline=$(edid_modeline_for "$(edid_display_info "$name")" "$width" "$height" "$refresh")
      [[ $modeline =~ ^modeline\ [0-9.\ ]+(\ [+-](hsync|vsync))*$ ]] || modeline=""
      [[ -z $modeline ]] || modelines=$(jq -c --arg n "$name" --arg m "$modeline" '. + {($n): $m}' <<<"$modelines")
    fi
  done < <(jq -r '.[] | select(.enabled != false) | [.name, .width, .height, .refreshRate] | @tsv' <<<"$payload")

  lines=$(jq -r --argjson live "$live" --argjson modelines "$modelines" --argjson workspaces "$workspaces" '
    def safe_desc: test("^[A-Za-z0-9 ._()+-]{1,120}$");
    def real_serial:
      ((. // "") | tostring | sub("^\\s+"; "") | sub("\\s+$"; "")) as $s
      | ($s | length) > 0
      and ($s | test("^((0x)?0+|(0x)?f+|(0x)?0*01010101|16843009)$"; "i") | not);
    ($live | map({key: .name, value: (.description // "")}) | from_entries) as $desc
    # Hyprland matches desc: by prefix. Identical monitors without a real serial
    # share one description, so a desc: rule would land on both of them; those,
    # any description that prefixes another connected one, and any external
    # monitor without a real serial (whose twin may connect later or have lost
    # its EDID) use the connector.
    | [$live[] | .description // "" | select(. != "")] as $descs
    | ($live | map({key: .name, value: (((.serial | real_serial) or (.name | test("^(eDP|LVDS|DSI)-"))))}) | from_entries) as $unique
    | def ident($name): (($desc[$name] // "") as $d
        | if $unique[$name] and ($d | safe_desc) and ([$descs[] | select(startswith($d))] | length) == 1
          then "desc:" + $d else $name end);
    def num: tostring;
    def quoted_list: map("\"\(.)\"") | join(", ");
    # Fixed order: the saved profile and live displays can list monitors in
    # different orders, and each rewrite of the file reloads Hyprland.
    sort_by(.name) | . as $payload
    | [.[] | select(.enabled == false) | ident(.name)] as $off
    | [.[] | select(.enabled != false)
        | "hl.monitor({ output = \"\(ident(.name))\", disabled = false, mode = \"\($modelines[.name] // "\(.width)x\(.height)@\(.refreshRate)")\", position = \"\(.x)x\(.y)\", scale = \(.scale | num), transform = \((.transform // 0) | num)"
          + (if (.mirrorOf // "") != "" then ", mirror = \"\(.mirrorOf)\"" else "" end) + " })"]
    # Hyprland loads these rules on every config load, plugged in or not. A
    # display kept off (usually the built-in panel, with only an external on)
    # therefore stays off only while a display this layout keeps on is
    # connected: unplugging it, or starting without it, must never leave every
    # screen dark. Connection is read from the DRM connector status, or for a
    # headless output (no connector) from the outputs Hyprland has.
    + (if ($off | length) == 0 then [] else [
        "local kept_on = { \([$payload[] | select(.enabled != false) | .name] | quoted_list) }",
        "local function connected(name, gone)",
        "  local found = false",
        "  for card = 0, 31 do",
        "    local status = io.open(\"/sys/class/drm/card\" .. card .. \"-\" .. name .. \"/status\", \"r\")",
        "    if status then",
        "      found = true",
        "      local state = status:read(\"l\")",
        "      status:close()",
        "      if state == \"connected\" then return true end",
        "    end",
        "  end",
        "  if found then return false end",
        "  for _, monitor in ipairs(hl.get_monitors()) do",
        "    if monitor.name == name and name ~= gone then return true end",
        "  end",
        "  return false",
        "end",
        "local function kept_on_connected(gone)",
        "  for _, name in ipairs(kept_on) do",
        "    if connected(name, gone) then return true end",
        "  end",
        "  return false",
        "end",
        "if kept_on_connected() then"]
      + [$off[] | "  hl.monitor({ output = \"\(.)\", disabled = true })"]
      + ["end",
        "hl.on(\"monitor.removed\", function(monitor)",
        "  if kept_on_connected(monitor and monitor.name) then return end"]
      + [$off[] | "  hl.monitor({ output = \"\(.)\", disabled = false, mode = \"preferred\", position = \"auto\", scale = \"auto\" })"]
      + ["end)"] end)
    + ($workspaces | to_entries | sort_by(.key | tonumber)
        | reduce .[] as $e ({seen: {}, out: []};
            .out += ["hl.workspace_rule({ workspace = \"\($e.key)\", monitor = \"\(ident($e.value))\", default = \(if .seen[$e.value] then "false" else "true" end), persistent = false })"]
            | .seen[$e.value] = true)
        | .out)
    | .[]' <<<"$payload") || return 0

  sync_omarchy_scale_knob "$payload"

  file=$(hyprland_rules_file)
  dir=${file%/*}
  omarchy_per_monitor_workspaces && release_remembered_workspaces "$file"
  mkdir -p "$dir" || return 0
  stage=$(mktemp "$dir/.displays-remembered.XXXXXX") || return 0
  {
    printf '%s\n' "-- Generated by the Better Displays Pro plugin (io.github.dragosol.better-displays-pro)."
    printf '%s\n' "-- Your last kept display layout, re-applied by Hyprland on every config load."
    printf '%s\n' "-- Delete this file to forget it. In ~/.config/hypr/monitors.lua only Omarchy's own"
    printf '%s\n' "-- omarchy_monitor_scale / omarchy_gdk_scale knobs are kept in step, as its scale tool does."
    printf '%s\n' "$lines"
  } >"$stage"
  chmod 644 "$stage"
  # Hyprland watches every file its config loads, so replacing this one reloads
  # the whole config, which fires configreloaded, which runs a restore that
  # syncs the rules again. Only replace the file when the rules changed.
  if [[ -f $file ]] && cmp -s -- "$stage" "$file"; then
    rm -f -- "$stage"
    return 0
  fi
  mv -f "$stage" "$file"
}

# Writes the rules for what is live right now, with the active profile's
# workspaces when that profile describes the connected displays.
sync_hyprland_rules_from_live() {
  local snapshot payload workspaces store names
  has_active_transaction && return 0
  snapshot=$(monitor_snapshot) || return 0
  payload=$(jq -c '[.topology[] | if .enabled == false then {name, enabled:false} else
    . as $t | (.mode | capture("^(?<w>[0-9]+)x(?<h>[0-9]+)@(?<r>[0-9.]+)$")) as $m
    | {name:$t.name,x:$t.x,y:$t.y,width:($m.w|tonumber),height:($m.h|tonumber),refreshRate:($m.r|tonumber),scale:$t.scale,transform:($t.transform // 0)}
      + (if $t.mirrorOf then {mirrorOf:$t.mirrorOf} else {} end) end]' <<<"$snapshot") || return 0
  workspaces='{}'
  if profile_store_load; then
    store=$(<"$(profile_store_file)")
    names=$(jq -c '[.topology[].name] | sort' <<<"$snapshot")
    workspaces=$(jq -c --argjson names "$names" '
      .activeProfileId as $active
      | ([.profiles[] | select(.id == $active and (.connectedSet | sort) == $names)
          | .topology.workspaces // {}][0]) // {}' <<<"$store" 2>/dev/null) || workspaces='{}'
    [[ -n $workspaces ]] || workspaces='{}'
  fi
  sync_hyprland_rules "$payload" "$workspaces"
}

# Automatic restoration puts displays back the way they were last kept, and
# keeps the result: a layout that was already confirmed once does not need a
# second confirmation every time it is plugged in. MemoryPlanner.js decides
# what to restore (an exact profile, a profile whose monitors moved connectors,
# or remembered per-monitor settings for a new combination). A notification
# offers one-click Undo, which reverts the live layout and forgets any profile
# the restore created.
#
# The runtime generation fence survives per-screen widget recreation: each
# observed connected set is handled once, and observing a different set re-arms
# it, even when that set is unknown or editing/busy prevents restoration.
# Put the layout from before a failed automatic restore back, but only onto
# the same displays: when the connected set changed meanwhile (a monitor was
# replaced on the same port), the old monitor's mode must not be forced onto
# the new one.
rollback_if_same_displays() {
  local generation="$1" previous="$2" fresh
  fresh=$(monitor_snapshot) || return 0
  [[ $(jq -r .hardwareGeneration <<<"$fresh") == "$generation" ]] || return 0
  apply_payload_settled "$previous" >/dev/null 2>&1 || true
}

auto_restore_layout() {
  local expected="$1" permission="$2"
  local snapshot generation store plan source monitors workspaces anchor previous
  local id undo_dir fresh confirmed before_active after_active created_profile title body
  local now last_attempt default_profile_name profile_label remembered_list
  snapshot=$(monitor_snapshot) || return 2
  generation=$(jq -r .hardwareGeneration <<<"$snapshot")
  [[ $generation == "$expected" ]] || return 0
  [[ ! -f $runtime_root/auto-generation || $(<"$runtime_root/auto-generation") != "$generation" ]] || return 0
  printf '%s\n' "$generation" >"$runtime_root/auto-generation"
  [[ $permission == allow ]] || return 0
  has_active_transaction && return 0
  find "$runtime_root" -mindepth 1 -maxdepth 1 -type d -name 'auto-*' -mmin +1440 \
    -exec rm -rf -- {} + 2>/dev/null || true
  profile_store_load || return 0
  store=$(<"$(profile_store_file)")
  plan=$(node "$script_dir/MemoryPlanner.js" "$store" "$snapshot" 2>/dev/null) || return 2
  source=$(jq -r '.source // "none"' <<<"$plan")
  [[ $source =~ ^(exact|moved|per-monitor)$ ]] || return 0
  monitors=$(jq -c .monitors <<<"$plan")
  workspaces=$(jq -c '.workspaces // {}' <<<"$plan")
  anchor=$(jq -r '.anchor // ""' <<<"$plan")
  [[ -z $anchor || $anchor =~ ^[A-Za-z0-9._:-]+$ ]] || anchor=""
  validate_payload "$monitors" && validate_workspace_payload "$workspaces" || return 0
  if topology_matches_snapshot "$monitors" "$snapshot"; then
    [[ $source == exact ]] && apply_workspace_payload "$workspaces"
    return 0
  fi
  validate_proposal "$monitors" "$snapshot" || return 0
  previous=$(jq -c '[.topology[] | if .enabled == false then {name, enabled:false} else
    . as $t | (.mode | capture("^(?<w>[0-9]+)x(?<h>[0-9]+)@(?<r>[0-9.]+)$")) as $m
    | {name:$t.name,x:$t.x,y:$t.y,width:($m.w|tonumber),height:($m.h|tonumber),refreshRate:($m.r|tonumber),scale:$t.scale,transform:$t.transform}
      + (if $t.mirrorOf then {mirrorOf:$t.mirrorOf} else {} end) end]' <<<"$snapshot") || return 2

  # A modeset can cause its own disconnect/reconnect burst, which would ask
  # for another restore. Allow one automatic modeset every 15 seconds; the
  # skipped generation stays consumed, so a burst cannot loop. Reload recovery
  # makes its own few bounded attempts and is not limited here, but its
  # modesets still start the 15 seconds.
  now=$(date +%s)
  if [[ ${AUTO_RESTORE_IGNORE_COOLDOWN:-0} != 1 ]]; then
    last_attempt=0
    [[ ! -f $runtime_root/auto-last-attempt ]] || last_attempt=$(<"$runtime_root/auto-last-attempt")
    [[ $last_attempt =~ ^[0-9]+$ ]] || last_attempt=0
    (( now - last_attempt >= ${AUTO_RESTORE_COOLDOWN:-15} )) || return 0
  fi

  # Identity can change between matching and applying (a dock re-enumerating).
  # Wait a moment and require the same displays again; never apply a plan made
  # for a different set.
  sleep "${AUTO_RESTORE_STABLE_SECONDS:-1}"
  fresh=$(monitor_snapshot) || return 2
  [[ $(jq -r .hardwareGeneration <<<"$fresh") == "$generation" ]] || return 1

  printf '%s\n' "$now" >"$runtime_root/auto-last-attempt"
  if ! apply_payload_settled "$monitors"; then
    rollback_if_same_displays "$generation" "$previous"
    return 1
  fi

  fresh=$(monitor_snapshot) || return 2
  [[ $(jq -r .hardwareGeneration <<<"$fresh") == "$generation" ]] || return 1
  apply_workspace_payload "$workspaces"
  confirmed=$(reconcile_actual "$monitors" "$fresh" "$previous")
  if jq -e '[.reasons[] | select(.code == "output-lost" or .code == "output-disabled")] | length > 0' \
      <<<"$confirmed" >/dev/null; then
    rollback_if_same_displays "$generation" "$previous"
    jq -c '.reasons' <<<"$confirmed" >&2
    return 1
  fi

  id="auto-$(date +%s%N)"
  undo_dir="$runtime_root/$id"
  mkdir -m 700 "$undo_dir"
  printf '%s\n' "$previous" >"$undo_dir/auto-undo.json"
  printf '%s\n' "$generation" >"$undo_dir/generation"

  created_profile=""
  if [[ $source != exact ]]; then
    before_active=$(jq -r '[.profiles[].id]' <<<"$store")
    persist_state "$(jq -c .payload <<<"$confirmed")" "$workspaces" auto "" "$anchor" || return 1
    after_active=$(jq -r .activeProfileId "$(profile_store_file)")
    jq -e --arg id "$after_active" 'index($id) == null' <<<"$before_active" >/dev/null \
      && created_profile=$after_active
  fi
  printf '%s\n' "$created_profile" >"$undo_dir/created-profile"
  [[ $source != exact ]] || sync_hyprland_rules "$(jq -c .payload <<<"$confirmed")" "$workspaces"

  [[ ${AUTO_RESTORE_QUIET:-0} == 1 && $source == exact ]] && return 0
  default_profile_name=$(plugin_t "profile.defaultName" "Current displays")
  case $source in
    exact) title=$(plugin_t "notify.restoredTitle" "Displays restored")
           profile_label=$(jq -r --arg def "$default_profile_name" '.profileName // $def' <<<"$plan")
           body=$(plugin_t "notify.restoredExactBody" 'Your saved layout "%1" is back. Click to undo.' "$profile_label") ;;
    moved) title=$(plugin_t "notify.restoredTitle" "Displays restored")
           body=$(plugin_t "notify.restoredMovedBody" "Your monitors moved ports; their saved layout followed them. Click to undo.") ;;
    *)     title=$(plugin_t "notify.rememberedTitle" "Displays remembered")
           remembered_list=$(jq -r '.remembered | join(", ")' <<<"$plan")
           body=$(plugin_t "notify.rememberedBody" "Applied the last settings for %1. Click to undo." "$remembered_list") ;;
  esac
  omarchy notification send -u low -t 8000 "$title" "$body" \
    --exec bash "$script_path" restore-undo "$id" >/dev/null 2>&1 || true
}

# Success when the live displays already match what automatic restore would
# apply, or when there is nothing remembered to apply.
remembered_layout_holds() {
  local snapshot store plan
  has_active_transaction && return 0
  profile_store_load || return 0
  snapshot=$(monitor_snapshot) || return 1
  store=$(<"$(profile_store_file)")
  plan=$(node "$script_dir/MemoryPlanner.js" "$store" "$snapshot" 2>/dev/null) || return 1
  [[ $(jq -r '.source // "none"' <<<"$plan") =~ ^(exact|moved|per-monitor)$ ]] || return 0
  topology_matches_snapshot "$(jq -c .monitors <<<"$plan")" "$snapshot"
}

# Undo for an automatic restore: put back the layout that was live before it,
# and forget a profile the restore created, so the next reconnect does not
# apply it again. A stale notification cannot undo anything once the displays
# have changed since.
undo_auto_restore() {
  local id="$1" undo_dir="$runtime_root/$1" previous generation snapshot created store
  [[ -f $undo_dir/auto-undo.json ]] || return 0
  previous=$(<"$undo_dir/auto-undo.json")
  generation=$(<"$undo_dir/generation")
  snapshot=$(monitor_snapshot) || return 2
  if [[ $(jq -r .hardwareGeneration <<<"$snapshot") != "$generation" ]]; then
    rm -rf -- "$undo_dir"
    return 0
  fi
  created=$(<"$undo_dir/created-profile")
  rm -f -- "$undo_dir/auto-undo.json"
  validate_payload "$previous" && apply_payload_settled "$previous"
  if [[ -n $created ]] && validate_id "$created" && profile_store_load; then
    store=$(jq -c --arg id "$created" '
      .profiles |= map(select(.id != $id))
      | if .activeProfileId == $id then .activeProfileId = (.profiles[-1].id // "") else . end
    ' "$(profile_store_file)")
    profile_store_save "$store"
  fi
  rm -rf -- "$undo_dir"
  sync_hyprland_rules_from_live
}

restore_layout() {
  local snapshot names store status profile_id profile
  has_active_transaction && return 0

  snapshot=$(monitor_snapshot) || return 2
  names=$(jq -c '[.topology[].name] | sort' <<<"$snapshot")

  if [[ -e $(profile_store_file) ]]; then
    profile_store_load || {
      echo "Saved display profile store is unreadable; not applied" >&2
      return 3
    }
    store=$(<"$(profile_store_file)")
    status=$(profile_store_status "$store" "$snapshot") || return 3
    profile_id=$(jq -r '.profileId' <<<"$status")
    if [[ $(jq -r '.status' <<<"$status") != exact || -z $profile_id ]]; then
      echo "Saved profile match is $(jq -r '.status' <<<"$status"); confirmation required; not applied" >&2
      return 3
    fi
    profile=$(jq -c --arg id "$profile_id" '.profiles[] | select(.id == $id)' <<<"$store")
    apply_profile_topology "$profile" "$snapshot"
    return
  fi

  if [[ -r $layout_file ]]; then
    if ! store=$(profile_store_import_v1 "$(<"$layout_file")" "$names"); then
      echo "Legacy layout does not match the current displays; not applied" >&2
      return 3
    fi
    profile_store_save "$store"
    profile=$(jq -c '.profiles[0]' <<<"$store")
    apply_profile_topology "$profile" "$snapshot"
    return
  fi
}

# Omarchy renders one bar widget per screen. Their Component.onCompleted hooks
# can all request restore together, so serialize snapshot/check/apply as one
# transaction. Later callers observe the first caller's applied topology and
# take the idempotent path above.
restore_layout_locked() {
  (
    take_lock
    restore_layout
  ) 9>"$runtime_root/restore.lock"
}

cleanup_transaction() {
  local transaction_dir="$1"
  rm -f "$transaction_dir/proposed.json" "$transaction_dir/previous.json" \
    "$transaction_dir/workspaces.json" "$transaction_dir/expires-at" \
    "$transaction_dir/scope" "$transaction_dir/version" "$transaction_dir/anchor.json" \
    "$transaction_dir/variant.json" "$transaction_dir/origin-screen" \
    "$transaction_dir/origin-workspace" \
    "$transaction_dir/base-hardware-generation" "$transaction_dir/base-snapshot-generation"
  rmdir "$transaction_dir/claim" 2>/dev/null || true
  rmdir "$transaction_dir" 2>/dev/null || true
}

cleanup_expired_transactions() {
  local transaction_dir expires_at now
  now=$(date +%s)
  for transaction_dir in "$runtime_root"/*; do
    [[ -f $transaction_dir/expires-at ]] || continue
    expires_at=$(<"$transaction_dir/expires-at")
    [[ $expires_at =~ ^[0-9]+$ ]] || continue
    (( expires_at <= now )) && cleanup_transaction "$transaction_dir"
  done
}

transaction_is_active() {
  local transaction_dir="$1"
  [[ -d $transaction_dir \
    && $(cat "$transaction_dir/version" 2>/dev/null) == 2 \
    && -f $transaction_dir/proposed.json \
    && -f $transaction_dir/previous.json \
    && -f $transaction_dir/workspaces.json \
    && -f $transaction_dir/anchor.json \
    && -f $transaction_dir/base-hardware-generation \
    && -f $transaction_dir/base-snapshot-generation \
    && -f $transaction_dir/expires-at \
    && -f $transaction_dir/scope ]]
}

transaction_is_pending() {
  local transaction_dir="$1"
  [[ ! -e $transaction_dir/claim ]] && transaction_is_active "$transaction_dir"
}

has_active_transaction() {
  local transaction_dir expires_at now
  now=$(date +%s)
  for transaction_dir in "$runtime_root"/*; do
    transaction_is_active "$transaction_dir" || continue
    expires_at=$(<"$transaction_dir/expires-at")
    [[ $expires_at =~ ^[0-9]+$ ]] || continue
    (( expires_at > now )) && return 0
  done
  return 1
}

has_pending_transaction() {
  local transaction_dir
  for transaction_dir in "$runtime_root"/*; do
    transaction_is_pending "$transaction_dir" && return 0
  done
  return 1
}

pending_transaction() {
  local transaction_dir transaction_id expires_at scope origin_workspace now remaining
  local best_id="" best_scope="" best_origin_screen="" best_origin_workspace=0 best_expiry=0

  now=$(date +%s)
  for transaction_dir in "$runtime_root"/*; do
    transaction_is_pending "$transaction_dir" || continue
    transaction_id=${transaction_dir##*/}
    validate_id "$transaction_id" || continue
    expires_at=$(<"$transaction_dir/expires-at")
    scope=$(<"$transaction_dir/scope")
    [[ $expires_at =~ ^[0-9]+$ && $scope =~ ^(layout|settings|topology)$ ]] || continue
    (( expires_at > now && expires_at > best_expiry )) || continue
    best_id=$transaction_id
    best_scope=$scope
    best_origin_screen=$(cat "$transaction_dir/origin-screen" 2>/dev/null || true)
    origin_workspace=$(cat "$transaction_dir/origin-workspace" 2>/dev/null || printf '0')
    [[ $origin_workspace =~ ^[0-9]+$ ]] || origin_workspace=0
    best_origin_workspace=$origin_workspace
    best_expiry=$expires_at
  done

  if [[ -z $best_id ]]; then
    printf '{}\n'
    return
  fi

  remaining=$((best_expiry - now))
  jq -cn --arg id "$best_id" --arg scope "$best_scope" \
    --arg originScreen "$best_origin_screen" \
    --argjson originWorkspace "$best_origin_workspace" \
    --argjson remainingSeconds "$remaining" \
    '{id: $id, scope: $scope, remainingSeconds: $remainingSeconds,
      originScreen: $originScreen, originWorkspace: $originWorkspace}'
}

claim_transaction() {
  mkdir "$1/claim" 2>/dev/null
}

# A preview that failed after part of it went live: put the previous layout
# back, with a config reload as the fallback. The transaction is forgotten
# only once the previous layout is really live again. Otherwise it stays
# pending, so the watchdog (already running) retries the revert.
restore_failed_preview() {
  local transaction_dir="$1" previous="$2" force="${3:-}" live
  live=$(monitor_snapshot 2>/dev/null) || live='{"topology":[]}'
  if [[ -n $force ]] || ! topology_matches_snapshot "$previous" "$live"; then
    apply_payload_settled "$previous" >/dev/null 2>&1 \
      || hyprctl reload >/dev/null 2>&1 || true
    live=$(monitor_snapshot 2>/dev/null) || live='{"topology":[]}'
  fi
  topology_matches_snapshot "$previous" "$live" && cleanup_transaction "$transaction_dir"
  return 0
}

preview_layout() {
  local transaction_id="$1"
  local proposed="$2"
  local previous="$3"
  local workspaces="$4"
  local scope="${5:-layout}"
  local anchor="${6:-}"
  local variant="${7:-}"
  local origin_screen="${8:-}"
  local origin_workspace="${9:-0}"
  local expected_generation="${10:-}"
  local duration="${LAYOUT_CONFIRM_SECONDS:-15}"
  local transaction_dir="$runtime_root/$transaction_id"
  local snapshot

  [[ $scope =~ ^(layout|settings|topology)$ && $duration =~ ^[0-9]+$ ]] || return 2
  [[ -z $anchor || $anchor =~ ^[A-Za-z0-9._:-]+$ ]] || return 2
  [[ -z $variant || $variant =~ ^(internal|external|extend|duplicate)$ ]] || return 2
  [[ -z $origin_screen || $origin_screen =~ ^[A-Za-z0-9._:-]+$ ]] || return 2
  [[ $origin_workspace =~ ^[0-9]+$ ]] || return 2
  validate_payload "$proposed" && validate_payload "$previous" \
    && validate_workspace_payload "$workspaces" || {
    echo "Invalid display layout" >&2
    return 2
  }

  cleanup_expired_transactions
  if has_pending_transaction; then
    echo "A display confirmation is already pending" >&2
    return 3
  fi
  if ! mkdir "$transaction_dir" 2>/dev/null; then
    echo "A display confirmation is already pending" >&2
    return 3
  fi
  # Expand the path now: by the time a RETURN trap fires, this function's
  # locals are already gone and "$transaction_dir" would be unbound.
  trap 'cleanup_transaction '"${transaction_dir@Q}"'' RETURN
  snapshot=$(monitor_snapshot) || return 2
  if [[ -n $expected_generation && $(jq -r .hardwareGeneration <<<"$snapshot") != "$expected_generation" ]]; then
    echo "Displays changed before automatic restore; preview not applied" >&2
    return 7
  fi
  if ! validate_proposal "$proposed" "$snapshot"; then
    echo "Proposed display layout is not applicable to the current outputs" >&2
    return 7
  fi
  printf '%s\n' "$proposed" >"$transaction_dir/proposed.json"
  printf '%s\n' "$previous" >"$transaction_dir/previous.json"
  printf '%s\n' "$workspaces" >"$transaction_dir/workspaces.json"
  printf '%s\n' '2' >"$transaction_dir/version"
  printf '%s\n' "$anchor" >"$transaction_dir/anchor.json"
  printf '%s\n' "$variant" >"$transaction_dir/variant.json"
  printf '%s' "$snapshot" | jq -r .hardwareGeneration >"$transaction_dir/base-hardware-generation"
  printf '%s' "$snapshot" | jq -r .snapshotGeneration >"$transaction_dir/base-snapshot-generation"
  printf '%s\n' "$(( $(date +%s) + duration ))" >"$transaction_dir/expires-at"
  printf '%s\n' "$scope" >"$transaction_dir/scope"
  printf '%s\n' "$origin_screen" >"$transaction_dir/origin-screen"
  printf '%s\n' "$origin_workspace" >"$transaction_dir/origin-workspace"
  # The watchdog starts before anything is applied, so a preview that hangs or
  # dies part-way is still reverted. It reverts only a transaction still
  # pending, so one already kept, reverted or cleaned up is left alone. It
  # waits a little longer than the on-screen countdown, which starts after
  # this returns, and has its own deadline.
  if [[ ${LAYOUT_WATCHDOG_DISABLED:-0} != 1 ]]; then
    setsid -f timeout -k 5 "$(( duration + 120 ))" \
      bash "$script_path" watchdog "$transaction_id" "$(( duration + 5 ))" \
      >/dev/null 2>&1 9>&-
  fi
  if ! apply_payload "$proposed"; then
    # Ordinary outputs and mirrored ones are separate compositor transactions,
    # so the first may already be live when a later one fails. Put the
    # previous layout back before forgetting the transaction.
    trap - RETURN
    restore_failed_preview "$transaction_dir" "$previous"
    return 1
  fi
  local applied_snapshot
  if ! applied_snapshot=$(wait_for_mirror_topology "$proposed"); then
    echo "Compositor did not resolve the requested mirror topology; preview reverted" >&2
    trap - RETURN
    restore_failed_preview "$transaction_dir" "$previous" force
    return 8
  fi
  trap - RETURN
}

keep_layout() {
  local transaction_dir="$runtime_root/$1"
  local profile_choice="${2:-auto}" source_profile_id="${3:-}"
  if [[ ! -f $transaction_dir/version ]]; then
    echo "Legacy display confirmation cannot be kept; it remains recoverable by reload" >&2
    return 6
  fi
  [[ -f $transaction_dir/proposed.json && -f $transaction_dir/previous.json ]] || return 4
  claim_transaction "$transaction_dir" || return 5

  local proposed previous workspaces anchor variant base_hardware snapshot confirmed
  proposed=$(<"$transaction_dir/proposed.json")
  previous=$(<"$transaction_dir/previous.json")
  workspaces=$(<"$transaction_dir/workspaces.json")
  anchor=$(<"$transaction_dir/anchor.json")
  variant=$(cat "$transaction_dir/variant.json" 2>/dev/null || true)
  base_hardware=$(<"$transaction_dir/base-hardware-generation")

  snapshot=$(monitor_snapshot)
  if [[ $(jq -r .hardwareGeneration <<<"$snapshot") != "$base_hardware" ]]; then
    echo "Displays changed during confirmation; Keep rejected" >&2
    rmdir "$transaction_dir/claim" 2>/dev/null || true
    return 7
  fi

  # Preview already applied this topology. Persist it without bouncing through
  # the fallback config, which would cause a second DRM modeset and recreate
  # screen-backed shell widgets. If the compositor drifted during confirmation,
  # repair it with the same runtime transaction instead of a full reload.
  if ! topology_matches_snapshot "$proposed" "$snapshot"; then
    if ! apply_payload_settled "$proposed"; then
      rmdir "$transaction_dir/claim" 2>/dev/null || true
      return 1
    fi
  fi
  if ! apply_workspace_payload "$workspaces"; then
    rmdir "$transaction_dir/claim" 2>/dev/null || true
    return 1
  fi

  # Keep persists only the confirmed, re-enumerated result.
  snapshot=$(monitor_snapshot)
  confirmed=$(reconcile_actual "$proposed" "$snapshot" "$previous")
  if [[ $(jq '.reasons | length' <<<"$confirmed") -gt 0 ]]; then
    jq -c '.reasons' <<<"$confirmed" >&2
  fi
  if ! persist_state "$(jq -c .payload <<<"$confirmed")" "$workspaces" \
      "$profile_choice" "$source_profile_id" "$anchor" "$variant"; then
    rmdir "$transaction_dir/claim" 2>/dev/null || true
    return 1
  fi
  cleanup_transaction "$transaction_dir"
}

save_workspace_layout() {
  local monitors="$1"
  local workspaces="$2"
  local anchor="${3:-}"
  validate_payload "$monitors" && validate_workspace_payload "$workspaces" || {
    echo "Invalid workspace layout" >&2
    return 2
  }
  persist_state "$monitors" "$workspaces" auto "" "$anchor"
  hyprctl reload >/dev/null
  apply_payload_settled "$monitors"
  apply_workspace_payload "$workspaces"
}

revert_layout() {
  local transaction_dir="$runtime_root/$1"
  [[ -f $transaction_dir/proposed.json && -f $transaction_dir/previous.json ]] || return 0
  claim_transaction "$transaction_dir" || return 0

  # Legacy transactions (no version file) still recover their previous live
  # geometry; they simply cannot be kept.
  local previous
  previous=$(<"$transaction_dir/previous.json")
  if ! apply_payload_settled "$previous"; then
    rmdir "$transaction_dir/claim" 2>/dev/null || true
    return 1
  fi
  cleanup_transaction "$transaction_dir"
}

revert_pending_layout() {
  local transaction_dir expires_at best_dir="" best_expiry=0
  for transaction_dir in "$runtime_root"/*; do
    transaction_is_pending "$transaction_dir" || continue
    expires_at=$(<"$transaction_dir/expires-at")
    [[ $expires_at =~ ^[0-9]+$ ]] || continue
    if (( expires_at > best_expiry )); then
      best_dir=$transaction_dir
      best_expiry=$expires_at
    fi
  done
  [[ -n $best_dir ]] || return 0
  revert_layout "${best_dir##*/}"
}

cancel_stale_transaction() {
  local transaction_dir="$runtime_root/$1"
  transaction_is_pending "$transaction_dir" || return 4
  claim_transaction "$transaction_dir" || return 5

  local base_hardware snapshot current_hardware previous recovery
  base_hardware=$(<"$transaction_dir/base-hardware-generation")
  snapshot=$(monitor_snapshot) || {
    rmdir "$transaction_dir/claim" 2>/dev/null || true
    return 1
  }
  current_hardware=$(jq -r .hardwareGeneration <<<"$snapshot")
  if [[ $current_hardware == "$base_hardware" ]]; then
    rmdir "$transaction_dir/claim" 2>/dev/null || true
    echo "Displays are unchanged; confirmation remains pending" >&2
    return 7
  fi

  previous=$(<"$transaction_dir/previous.json")
  recovery=$(recovery_payload_for_snapshot "$previous" "$snapshot")
  if ! validate_payload "$recovery" || ! validate_proposal "$recovery" "$snapshot" \
      || ! apply_payload "$recovery"; then
    rmdir "$transaction_dir/claim" 2>/dev/null || true
    echo "Displays changed and safe preview recovery failed; confirmation remains recoverable" >&2
    return 1
  fi

  cleanup_transaction "$transaction_dir"
  echo "Displays changed during confirmation; preview canceled" >&2
}

command=${1:-}

case "$command" in
  preview|keep|revert|revert-pending|cancel-stale|watchdog|restore|auto-restore|restore-after-reload|restore-undo|pending)
    prepare_runtime_root
    ;;
esac

case "$command" in
  preview)
    (( $# >= 5 && $# <= 10 )) || exit 2
    transaction_id=${2:-}
    validate_id "$transaction_id" || exit 2
    ( take_lock
      preview_layout "$transaction_id" "$3" "$4" "$5" "${6:-layout}" "${7:-}" "${8:-}" "${9:-}" "${10:-0}"
    ) 9>"$runtime_root/restore.lock"
    ;;
  keep)
    (( $# == 2 || $# == 4 )) || exit 2
    transaction_id=${2:-}
    validate_id "$transaction_id" || exit 2
    [[ $# == 2 || $3 =~ ^(update-profile|fork-profile)$ ]] || exit 2
    [[ $# == 2 ]] || validate_id "$4" || exit 2
    keep_layout "$transaction_id" "${3:-auto}" "${4:-}"
    ;;
  revert)
    (( $# == 2 )) || exit 2
    transaction_id=${2:-}
    validate_id "$transaction_id" || exit 2
    revert_layout "$transaction_id"
    ;;
  revert-pending)
    (( $# == 1 )) || exit 2
    revert_pending_layout
    ;;
  cancel-stale)
    (( $# == 2 )) || exit 2
    transaction_id=${2:-}
    validate_id "$transaction_id" || exit 2
    cancel_stale_transaction "$transaction_id"
    ;;
  watchdog)
    (( $# == 3 )) || exit 2
    transaction_id=${2:-}
    validate_id "$transaction_id" || exit 2
    [[ $3 =~ ^[0-9]+$ ]] || exit 2
    sleep "$3"
    # A revert the compositor refuses is retried a few times; a transaction
    # kept, reverted or cleaned up in the meantime ends the loop. The last
    # resort is a config reload, which puts the remembered layout back.
    for (( attempt = 1; attempt <= ${WATCHDOG_ATTEMPTS:-4}; attempt++ )); do
      revert_layout "$transaction_id" && exit 0
      sleep "${WATCHDOG_RETRY_SECONDS:-5}"
    done
    transaction_is_pending "$runtime_root/$transaction_id" \
      && hyprctl reload >/dev/null 2>&1
    exit 1
    ;;
  restore-undo)
    (( $# == 2 )) && [[ $2 =~ ^auto-[0-9]+$ ]] || exit 2
    # History survives notification expiry. A stale Undo must not touch a
    # later manual transaction, or a restore made for a different display set.
    if [[ -f $runtime_root/$2/auto-undo.json ]]; then
      ( take_lock; undo_auto_restore "$2" ) 9>"$runtime_root/restore.lock"
      exit
    fi
    [[ -f $runtime_root/$2/proposed.json ]] || exit 0
    revert_layout "$2"
    ;;
  restore-after-reload)
    (( $# == 1 )) || exit 2
    # A config reload or shell restart changes no hardware, so the generation
    # fence would skip it. Hyprland applies reloaded monitor rules over the
    # next frames and can overwrite a restore made too early, so re-check the
    # settled result and restore again until it holds.
    ( take_lock
      attempts=${RELOAD_RESTORE_ATTEMPTS:-4}
      settle=${RELOAD_RESTORE_SETTLE:-1.5}
      for ((attempt = 1; attempt <= attempts; attempt++)); do
        rm -f -- "$runtime_root/auto-generation"
        AUTO_RESTORE_QUIET=1 AUTO_RESTORE_IGNORE_COOLDOWN=1 auto_restore_layout \
          "$(monitor_snapshot | jq -r .hardwareGeneration)" allow || true
        sleep "$settle"
        if remembered_layout_holds; then
          sync_hyprland_rules_from_live
          break
        fi
      done
    ) 9>"$runtime_root/restore.lock"
    ;;
  auto-restore)
    (( $# == 3 )) || exit 2
    [[ $2 =~ ^[a-f0-9]{64}$ && $3 =~ ^(allow|block)$ ]] || exit 2
    ( take_lock; auto_restore_layout "$2" "$3" ) 9>"$runtime_root/restore.lock"
    ;;
  restore)
    (( $# == 1 )) || exit 2
    restore_layout_locked
    ;;
  pending)
    (( $# == 1 )) || exit 2
    pending_transaction
    ;;
  profile-status)
    (( $# == 1 )) || exit 2
    snapshot=$(monitor_snapshot) || exit 2
    if profile_store_load; then
      profile_store_status "$(<"$(profile_store_file)")" "$snapshot"
    else
      printf '%s\n' '{"status":"new","profileId":"","legacyConnectorOnly":false,"matches":[],"unmatchedSavedNames":[]}'
    fi
    ;;
  profiles)
    (( $# == 1 )) || exit 2
    snapshot=$(monitor_snapshot) || exit 2
    if profile_store_load; then
      store=$(<"$(profile_store_file)")
      status=$(profile_store_status "$store" "$snapshot") || exit 2
      jq -cn --argjson store "$store" --argjson match "$status" '
        {activeProfileId: $store.activeProfileId,
         activeAnchor: ([ $store.profiles[]
           | select(.id == $store.activeProfileId) | .topology.anchor // "" ][0] // ""),
         activeVariants: ([ $store.profiles[]
           | select(.id == $store.activeProfileId) | .topology.variants // {} ][0] // {}),
         profiles: [$store.profiles[] | {id, name, connectedSet}], match: $match}'
    else
      printf '%s\n' '{"activeProfileId":"","activeAnchor":"","activeVariants":{},"profiles":[],"match":{"status":"new","profileId":"","matches":[]}}'
    fi
    ;;
  profile-action)
    (( $# >= 3 )) || exit 2
    action=${2:-}
    profile_id=${3:-}
    validate_id "$profile_id" || exit 2
    case "$action" in
      rename) (( $# == 4 )) || exit 2; profile_store_rename "$profile_id" "$4" ;;
      duplicate) (( $# == 4 )) || exit 2; profile_store_duplicate "$profile_id" "$4" >/dev/null ;;
      select) (( $# == 3 )) || exit 2; profile_store_select "$profile_id" ;;
      delete) (( $# == 4 )) && [[ ${4:-} == confirmed ]] || exit 2; profile_store_delete "$profile_id" confirmed ;;
      *) exit 2 ;;
    esac
    ;;
  save-workspaces)
    (( $# == 3 || $# == 4 )) || exit 2
    save_workspace_layout "$2" "$3" "${4:-}"
    ;;
  *)
    echo "Usage: apply-layout.sh preview ID PROPOSED_JSON PREVIOUS_JSON WORKSPACES_JSON [SCOPE] [ANCHOR] [PRESET] [ORIGIN_SCREEN] [ORIGIN_WORKSPACE] | keep ID [update-profile|fork-profile PROFILE_ID] | revert ID | revert-pending | cancel-stale ID | auto-restore GENERATION allow|block | restore-undo AUTO_ID | restore | pending | profiles | profile-action ACTION ID [VALUE] | save-workspaces MONITORS_JSON WORKSPACES_JSON [ANCHOR]" >&2
    exit 2
    ;;
esac
