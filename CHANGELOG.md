# Changelog

All notable user-visible changes to Better Displays Pro will be documented here.

## [1.1.9] - 2026-12-31

### Fixed

- Remembered Hyprland rules (`displays-remembered.lua`) are now written in a
  fixed order sorted by connector name, so alternating between a saved
  profile's monitor order and Hyprland's live order no longer rewrites the
  file and triggers a reload loop. Thanks @custosonlinux (#15).
- External monitors without a real serial (including empty and placeholder EDID
  serials such as `0x01010101` or all zeros) now always use connector names in
  `displays-remembered.lua` instead of `desc:`, so an identical twin that
  connects later or recovers after an EDID read failure is never matched by its
  sibling's rule. Thanks @custosonlinux (#15).

## [1.1.8] - 2026-12-21

### Added

- Localization support via Omarchy's `Commons.Translations` (`i18n/en.json`),
  following the desktop language live without restarting the shell, with an
  English fallback on Omarchy 4.0 shells that don't ship the translation API.
  Thanks @yeggis (#14).
- Turkish (`tr`) translation (`i18n/tr.json`), including localized auto-restore
  notifications and number formatting. Thanks @yeggis (#14).
- Finer text size stops: 13, 15 and 18 px join the slider, for in-between
  sizes on 27" 1440p and similar screens. Thanks @yeggis (#13).
- A 1.33 scale preset (1920x1080 logical on a 1440p screen). Thanks @yeggis
  (#13).

## [1.1.7] - 2026-12-08

### Fixed

- Some monitors briefly disconnect when their mode changes, and automatic
  restore could answer that with another modeset. It now modesets at most
  once every 15 seconds, and checks the displays are still the same a moment
  before applying. Reload
  recovery keeps its own short retries. Thanks @calmasacow (#8).
- When an automatic restore fails while a monitor is replaced on the same
  port, the old monitor's layout is no longer forced onto the new one.
  Thanks @calmasacow (#8).
- The Keep/Revert countdown closes the panel and the fullscreen arranger, so
  they can no longer cover it or hold its keyboard input. Thanks @calmasacow (#8).
- With a Turkish locale, monitor and profile names containing "i" or "I"
  (such as HDMI-A-1) failed validation, so those displays could not be read
  or applied. Name checks now use the C collation order, also when the
  locale is set through LC_ALL. Thanks @yeggis (#11).

## [1.1.6] - 2026-11-23

### Fixed

- A preview that failed part-way could be left half-applied if putting the
  previous layout back failed as well. Its recovery record was removed anyway,
  so nothing tried again. It is now kept until the previous layout is really
  back, and the rollback watchdog retries the revert, with a config reload as
  the last resort.
- Closing the shell or a bar while a helper was running could leave that
  helper going until its own deadline. Its programs now end with it.
- Several test checks that were meant to fail on a match never could, because
  of how the shell treats negated commands. They now fail properly, and all of
  them pass.

## [1.1.5] - 2026-11-17

### Fixed

- When Hyprland rejects a layout or a workspace rule, the error now says why.
  `hyprctl eval` reports Lua errors on stdout, which was being thrown away, so
  the reason always came back empty. Thanks to @kansoit (#6).
- The release checks pass on a machine running Omarchy 4.5. One test still
  picked up the host's own Omarchy install. Thanks to @kansoit (#10).

### Documentation

- The README and security notes now say exactly what the plugin writes: the
  remembered-rules file, and in `monitors.lua` only Omarchy's two scale knobs,
  never your monitor rules. Thanks to @kansoit (#7).

## [1.1.4] - 2026-11-16

### Fixed

- Empty workspaces no longer get stuck on the bar. Workspace rules were always
  written as persistent, so Hyprland kept every assigned workspace alive even
  when empty. They now only say where a workspace opens.
- On Omarchy 4.5 and later, which gives every monitor its own block of
  workspaces, the plugin no longer assigns workspaces as one flat 1–10 range.
  The workspace row is hidden, no workspace rules are written or applied, and
  the persistent rules an earlier version left behind are released.

## [1.1.3] - 2026-11-13

### Fixed

- The profile name field no longer reads the clipboard on its own. An editable
  Qt text field fetches the whole clipboard every time it changes, with no size
  or time limit, inside the shared shell; a misbehaving clipboard owner could
  stall it. The field is now typed into by the plugin itself, and paste is not
  offered there.
- Every helper the panel runs has an overall deadline, capped output, and ends
  everything it started when it stops. A helper that fails to start can no
  longer leave the panel stuck as busy.
- A preview that failed half-way (for example, when the mirrored part of a
  layout was rejected after the rest had been applied) is now put back to the
  previous layout instead of being left half-applied. The rollback watchdog
  starts before anything is applied.

## [1.1.2] - 2026-11-11

### Fixed

- A laptop could be left with no working screen. With a layout kept where the
  built-in panel is off and only an external display is on, unplugging that
  display, or starting the laptop without it, kept the panel off as well, and
  Omarchy's own recovery could not turn it back on. A display kept off now
  stays off only while a display the layout keeps on is connected: the panel
  comes back on as soon as the external display is unplugged, and is never
  switched off at startup without it. The remembered rules file is rewritten
  in the new form the next time Better Displays Pro starts with a screen (#3).
- Identical monitors without serial numbers can be arranged and remembered.
  They share one monitor description, so the remembered rule for one of them
  was also applied to the other, which sent one onto the other's position
  and, after a reboot, could reload Hyprland over and over. They are now told
  apart by the port they are plugged into. A saved layout for them is also
  restored as kept, instead of having them moved to the right after every
  Hyprland reload, and twins on ports with the same number (DP-1 and HDMI-A-1)
  no longer count as an uncertain match (#1).
- Headless outputs, such as an iPad through Sidecar, can be arranged. They run
  at a size they do not advertise, so every layout that included one was
  refused, and automatic restore moved them back to the right of the other
  displays. Their current mode is now accepted, and a display with no identity
  to remember keeps its position unless it overlaps another display (#4).

## [1.1.1] - 2026-11-02

### Fixed

- The panel rendered black on Qt 6.12. Qt 6.12 added its own `Color` type to
  QtQuick, and it hid Omarchy's `Color` palette from `qs.Commons`, so every
  theme colour came out undefined. Theme colours are now read as
  `Commons.Color`, the form Omarchy's own shell uses.

## [1.1.0] - 2026-10-07

### Fixed

- The native mode is now taken from the timing a panel explicitly flags as
  preferred, rather than from whichever modeline happens to come first. Some
  panels list a compatibility timing in the base block and only mark the real
  native timing as preferred in a CTA extension block, so their true native
  resolution was reported as something lower and was hard to find. Seen on a
  Samsung C49RG9x, which listed 3840x1080 as native while explicitly preferring
  5120x1440.
- A profile that matches a display only weakly can be kept instead of being
  forked into a new one. EDID details can shift between boots on the same
  physical panel, which used to produce a second profile and send you back to
  Identify; choosing Keep now updates the profile you already have.

Both fixed by Clément Beaujoin (#2).

## [1.0.1] - 2026-09-24

### Fixed

- Displays now always snap to each other. Dropping a display more than a few
  pixels from an edge used to leave it where it landed: a gap the cursor could
  not cross, or an overlap that drew the cursor and dragged windows on both
  screens. A dropped display now attaches to the nearest free edge of another
  display (tops and bottoms still align when dropped close to them), and the
  rest of the arrangement is reconnected if it was the display joining them.
- Changing a display's scale, resolution or rotation keeps its neighbours
  attached: displays to its right or below it move by the change in size,
  instead of being overlapped or left behind a gap.
- Every layout is checked for gaps and overlaps before it is applied,
  whichever control produced it.
- Arrow-key nudges slide a display along the edge it is attached to.

### Changed

- Hotplug detection is event-driven while the panel is closed (screen list,
  Hyprland monitor events, a udev DRM watch) instead of a 5-second poll.

## [1.0.0] - 2026-09-14

First release of Better Displays Pro (`io.github.dragosol.better-displays-pro`), forked from Monitor
Studio (commit `0fe80be`).

### Added

- A single wide panel, sized to fit a 1280×720 screen, with every control
  visible: display cards with on/off switches, layout presets, brightness and
  text size on the left; arrangement, workspaces and profiles in the centre;
  the selected display's settings on the right.
- EDID modeline decoding (`edid-decode -X`, cached per EDID hash). The native
  resolution and timings Hyprland did not advertise are offered and marked
  "from EDID".
- Native-mode insight per display (native, better mode available, limited by
  the connection) with a one-click recommended mode.
- EDID-only modes are applied as exact Hyprland modelines, validated, kept and
  restored like advertised modes.
- A density-based scale suggestion from the monitor's physical size.
- Refresh rate and rotation as one-click buttons; resolutions sorted native
  first, then by size.
- Displays remember their last kept state. A known set is restored and kept
  when it connects (no 15-second confirmation), a set whose monitors moved
  ports follows them, and a new combination gets each recognised monitor's last
  mode, scale, rotation and relative position. It is saved automatically, with
  a one-click Undo notification.
- The remembered layout also comes back after a Hyprland config reload (saving
  a file in `~/.config/hypr`, changing the Omarchy theme) and after the shell
  restarts, re-checking until Hyprland's reloaded monitor rules have settled.
- Kept layouts are written as Hyprland rules to
  `~/.local/state/omarchy/toggles/hypr/displays-remembered.lua`, so events
  that re-apply config monitor rules (switching a workspace between dwindle
  and scrolling, config reloads) keep the layout instead of blanking the
  displays twice.

### Changed

- When several profiles match a connected set, the most recently updated one
  wins after the active profile.

### Fixed

- Hyprland no longer reloads its whole config every two seconds. The
  remembered-layout rules file was rewritten on every restore check even when
  nothing changed; Hyprland watches that file, so each rewrite reloaded the
  config and triggered the next check. The file is now replaced only when its
  rules change.

- Settings changes on a display running a custom modeline no longer fail with
  "not advertised by this output": the drifted refresh the compositor reports
  maps back to the EDID timing.
- The native-mode card never suggests a lower refresh rate than the one
  running; a faster EDID-only timing is offered as "Try".
- Arrangement tiles show the real mode and scale (for example
  `3440 × 1440 · 2x`) instead of the scaled logical size.

## Monitor Studio history

## [Unreleased]

### Added

- Exact trusted connected-set restore after settled hotplug and startup through
  the normal 15-second preview/watchdog, with per-generation loop suppression
  and cross-panel editing guards. Connector-only legacy matches are excluded.
- Separate actionable Undo/Open restore notifications using the installed Omarchy
  single-click argv API. Neither action silently confirms a preview.
- Read-only Display Health, allowlisted sanitized clipboard reports, and explicit
  side-by-side repair through the existing confirmation transaction.
- New connected-set Extend/Mirror/manual recommendations based only on advertised
  modes, conservative refresh selection and valid existing scale/rotation.
- Fake-compositor and pure/QML-control-flow regression coverage for these paths.

- Public release documentation, security boundary, and aggregate verification.
- Per-display rotation controls for landscape, portrait, and inverted orientations.
- Per-display refresh-rate selection, filtered to modes supported at the chosen resolution.
- Coalesced display hot-plug refreshes with automatic cancellation and safe
  recovery when hardware changes during a layout confirmation.
- Identity-aware connected-set profiles: exact sets restore automatically,
  moved monitors require confirmation, and confirmed moves can update or fork
  a profile explicitly.
- Profile management for naming, selecting, duplicating, and confirmed deletion,
  with plain-language exact, moved, weak, ambiguous, and new-set guidance.
- Persistent anchor-display selection with signed, anchor-relative profile
  coordinates that remain independent of transient keyboard or pointer focus.
- Keyboard-accessible display identification overlays, an immediate read-only
  Refresh action, and explicit active, disabled, and transitioning status.
- Internal only, External only, and Extend presets using the same guarded
  preview transaction, with remembered per-profile topology variants.
- Duplicate mode with advertised-mode validation, an up-front compatibility
  summary, and exact rollback to the previous extended or mirrored grouping.
- Connector transport and structured constraint explanations, including saved
  compositor adjustments, plus an independent emergency-revert IPC command.

### Fixed

- Normalize Hyprland's numeric mirror-source IDs before they reach the panel,
  so Duplicate can reliably return to Extend, Internal only, or External only.
- Preserve each display's current advertised mode for mixed-aspect Duplicate,
  and warn that Hyprland's mirror path may stretch or crop the image.
- Show profile update and save-as-new actions directly in the display
  confirmation overlay when known monitors move connectors, and explain when
  uncertain matches must be identified instead of silently disabling Keep.
- Keep the 15-second display confirmation and applied geometry visible when a
  display change recreates the shell's per-screen monitor panel.
- Clear Duplicate mirroring when switching to Extend, Internal only, or
  External only, including recovery from previously saved mirrored variants.
- Recover pending confirmations as soon as a replacement bar widget loads,
  queue state refreshes instead of dropping them while a read is in flight, and
  avoid a full Hyprland reload when keeping a display layout.
- Register the custom monitor IPC handler on one deterministic screen instance,
  avoiding duplicate-handler races when per-screen bar widgets are rebuilt.

### Security

- Render monitor-provided make, model, description, and connector labels as
  plain text, and exclude them from tooltips that use automatic text parsing.
- Reject symbolic links and foreign-owned runtime paths, and enforce private
  permissions before creating display transaction or restore-lock files.

## [1.0.0] - Unreleased

### Added

- Responsive drag-and-drop monitor arrangement with a full-screen editor.
- Friendly monitor labels and recommended per-display resolutions.
- Per-display resolution and scale previews with a 15-second safety rollback.
- Workspace-to-monitor assignment for workspaces 1–10.
- Self-contained persistence that does not edit Hyprland user configuration.
