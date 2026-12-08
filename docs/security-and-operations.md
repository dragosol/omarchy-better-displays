# Security and Operations

## Execution boundary

Displays executes inside the long-running, unsandboxed Omarchy
Quickshell process. QML launches repository-local Bash scripts and installed
Omarchy/Hyprland commands. It does not elevate privileges or download code.

### Commands

| Command | Purpose |
|---|---|
| `hyprctl monitors all -j` | Read connected display state and modes |
| `hyprctl workspaces -j` | Read active workspace placement |
| `hyprctl workspacerules -j` | Read configured workspace rules |
| `hyprctl eval` | Preview, restore, and keep monitor/workspace Lua statements |
| `hyprctl reload` | Clear superseded runtime workspace rules when saving workspace assignments; last-resort mirror recovery |
| `omarchy-brightness-display` | Read or set focused-display brightness |
| `omarchy-hyprland-monitor-scaling` | Read the current monitor scale |
| `omarchy-display-text-size` | Set Omarchy shell and GTK text size |
| `edid-decode` | Optionally read the native EDID resolution |
| `node ProfileMatcher.js` | Compare normalized connected-display identities with saved profiles |

The scripts also use Bash, Node.js, `jq`, `awk`, `sha256sum`, `readlink`, `head`,
`stat`, `chmod`, `mktemp`, `mkdir`, `mv`, `rm`, `rmdir`, `sleep`, and `setsid`.

Monitor-rule settlement is bounded to 40 snapshots (two seconds) by default
and at most 100 snapshots. During that interval, both pending and claimed
Keep/Revert transactions block recreated shell panels from replaying an older
saved topology. Expired claims do not block restore.

## Filesystem writes

| Path | Contents | Lifetime |
|---|---|---|
| `${XDG_RUNTIME_DIR:-/tmp}/omarchy-displays/` | Mode `0700` preview transactions and before/proposed JSON; the last automatic-restore generation and attempt time | Removed after Keep/Revert; stale data disappears with the runtime directory |
| `${XDG_RUNTIME_DIR:-/tmp}/omarchy-displays-edid/` | Mode `0600` EDID hash/native-resolution cache | Runtime cache |
| `${XDG_STATE_HOME:-~/.local/state}/omarchy/displays/profiles.json` | Mode `0600` versioned profile store (schema v2): profiles, connected sets, topology, workspace assignments | Persists until the user removes it |
| `${XDG_STATE_HOME:-~/.local/state}/omarchy/displays/layout.json` | Legacy schema-v1 layout, retained as a recovery backup after migration | Removed only after the first confirmed v2 Keep; pre-migration files are never deleted without a match |
| `${XDG_STATE_HOME:-~/.local/state}/omarchy/toggles/hypr/displays-remembered.lua` | Mode `0644` `hl.monitor` and `hl.workspace_rule` calls for the last kept layout (no workspace rules with Omarchy's per-monitor workspaces), built from validated names and numbers, plus the guard that keeps a display off only while a display the layout keeps on is connected; Omarchy loads it after `monitors.lua` on every config load | Rewritten on change; persists until the user removes it |
| `${XDG_CONFIG_HOME:-~/.config}/hypr/monitors.lua` | Only the `omarchy_monitor_scale` and `omarchy_gdk_scale` lines, when both the file and Omarchy's laptop-display helper are present, kept in step with the internal panel's kept scale like `omarchy-hyprland-monitor-scaling` | Written only when the value changes |

State and runtime writes use private permissions and same-directory temporary files followed by
atomic rename. Runtime paths must be user-owned, non-symlink directories;
`XDG_RUNTIME_DIR` is additionally required to deny group and other access. The
plugin does not edit the monitor rules in `monitors.lua`, `hyprland.lua`,
shell configuration, or package-owned files; in `monitors.lua` it only
rewrites the two Omarchy scale knobs listed above.

### Schema-v2 profile contents

Each profile has a validated ID/name, sorted connected set, identity evidence,
timestamps, and one active topology. A topology contains the complete monitor
records, workspace assignments, a persistent anchor, and optional confirmed
variants for Internal only, External only, Extend, and Duplicate. Signed
coordinates are stored relative to the anchor. Existing schema-v2 profiles
without anchors or variants remain readable and gain those fields on a later
confirmed Keep.

## Input validation

- Monitor identifiers allow only ASCII letters, digits, `.`, `_`, `:`, and `-`.
- Signed anchor-relative coordinates are integers within `-100000..100000`.
- Width and height are positive integers capped at `32768`.
- Refresh rates must be positive and no greater than `1000`.
- Scale must be within `0.5..4`.
- Display transforms must be integers within Hyprland's supported `0..7` range.
- Workspace keys are limited to `1..10` and values use the monitor-identifier
  allowlist. Workspace rules are written with `persistent = false`. When
  Omarchy's per-monitor workspaces are present
  (`$OMARCHY_PATH/default/hypr/monitor-workspaces.lua`), none are written or
  applied, and the persistent rules an earlier version wrote are released with
  one `hyprctl eval` built only from lines in the plugin's own remembered-rules
  file that match the exact generated shape.
- Transaction identifiers use the same conservative identifier allowlist.

The script builds Lua only after validation and sends it as one argument to
`hyprctl eval`; it does not evaluate payloads as shell source.

## Display metadata rendering

Monitor make, model, and description fields can originate in external display
EDID data. They remain untrusted when transformed into friendly labels by the
UI model. Every QML `Text` sink that receives monitor-derived strings declares
`Text.PlainText`, preventing rich-text and resource markup interpretation.

The shared Omarchy `Button` tooltip renders with automatic text detection and
does not expose a format override. Displays therefore keeps EDID-derived
labels out of those tooltips and uses trusted static workspace guidance there.

## Apply/Keep/Revert transaction

1. **Apply** validates proposed and previous states, creates a private runtime
   transaction, and changes only the live monitor layout.
2. A detached watchdog, started before anything is applied and with its own
   deadline, waits the 15-second confirmation plus 5 seconds. It reverts only
   a transaction that is still pending. A revert the compositor refuses is
   retried (four attempts, five seconds apart), with a config reload as the
   last resort.
3. **Keep** claims the transaction, atomically saves the confirmed topology
   into the versioned profile store (schema v2), repairs any compositor drift
   through the runtime monitor transaction, reapplies workspace state, and
   removes the transaction. The first confirmed v2 Keep also retires the
   retained schema-v1 backup. Workspace-only saves may reload Hyprland to clear
   superseded runtime workspace rules.
4. **Revert**, closing the panel, or watchdog expiry claims the transaction,
   reapplies the previous live monitor state, and removes the transaction.
5. A claim directory prevents Keep and Revert from winning simultaneously.
6. Monitor arrival/removal events are coalesced for a one-second quiet window
   (three-second maximum). If the hardware generation changes during a preview,
   the transaction is claimed and canceled without writing profile state. The
   recovery path restores compatible before-settings for outputs that remain,
   retains freshly enumerated settings for changed/new outputs, and guarantees
   at least one currently available display stays enabled.
7. `omarchy shell omarchy.monitor revert` invokes `revert-pending` without
   depending on the panel's visible screen. It races through the same atomic
   claim as Keep, the panel Revert, and the watchdog; repeated calls are safe.
   No global binding is installed—users may bind that command explicitly.

## Guarded restore and migration

- Restore re-enumerates the current displays and applies the active profile
  only when every saved identity is an exact match. A moved, weak, ambiguous,
  or new set performs no `hyprctl eval` and reports a recoverable status
  instead. Connector-only legacy profiles retain their original exact-name
  behavior until their first confirmed v2 Keep records strong identities.
- Confirming a moved layout requires an explicit `update-profile` or
  `fork-profile` choice. Forking preserves the source profile; updating changes
  only the selected profile. Neither path modifies unrelated profiles.
- Profile rename, selection, duplication, and confirmed deletion mutate only
  `profiles.json`; they never invoke `hyprctl` or change the live topology.
- Schema-v1 `layout.json` is imported atomically as a legacy profile only when
  its monitor set exactly matches the current connected set. Mismatched or
  malformed v1/v2 state is never applied and never overwritten; the v1 backup
  remains until the first confirmed v2 Keep.

Match status is deliberately visible: `exact` may restore, `moved` requires an
update-or-fork decision and fresh mode validation, `weak` and `ambiguous`
require Identify/manual confirmation, and `new` creates a separate connected-
set profile. The one exception is automatic restore of a `weak` match in which
every display is on the very connector it was kept on (identical monitors
without serials can never match more strongly): it restores that profile as
kept and updates nothing. Discovery and Refresh never write profile state.

## Failure and recovery

- Invalid input exits before running `hyprctl` or writing persistent state.
- A failed preview remains uncommitted and reports an error in the panel. If
  part of it was already applied (ordinary outputs and mirrored ones are
  separate compositor transactions), the previous layout is put back first.
  If that fails too, the transaction stays pending until the watchdog's
  retries put it back.
- Every helper the panel starts runs through `bounded.sh` with an overall
  deadline, capped stdout and stderr, and its whole process group ended with
  it. That holds when the runner is killed outright too (Quickshell kills a
  destroyed panel's processes with SIGKILL): `setpriv --pdeathsig` gives
  `timeout` a SIGTERM when the runner dies, which it passes to the group.
  Programs inside them (`hyprctl`, `edid-decode`, the brightness tool)
  have their own deadlines too. `BoundedProcess.qml` reports exactly one
  result per helper, also when the program never starts, so busy state always
  clears. Waits for the shared restore lock are finite (30 seconds).
- The profile-name field is read-only to Qt and typed into by
  `TextEditing.js`, so it never reads the clipboard; paste is not offered.
- A failed Keep leaves its transaction available rather than silently claiming
  success.
- A hot-plug during confirmation cannot be kept accidentally; the stable
  post-burst snapshot cancels the preview and restores a usable live topology.
- `hyprctl reload` returns to the user's Hyprland configuration without reading
  the plugin state file.
- Removing the saved JSON prevents the plugin from restoring it on its next
  load.

Structured reason codes turn missing outputs, unavailable modes, compositor
adjustments, and runtime rejections into actionable plain-text UI. Link/GPU
bandwidth cannot always be predicted from advertised modes; those failures are
learned from the compositor during preview and remain protected by rollback.

See [`acceptance-matrix.md`](acceptance-matrix.md) for fixture, transaction,
and available-hardware release evidence.

## Known operational limitation

The plugin restores kept state when its enabled bar widget is instantiated, not
before the Omarchy shell starts. At login, Hyprland may briefly use the user's
ordinary monitor rules before Displays reapplies its state.
