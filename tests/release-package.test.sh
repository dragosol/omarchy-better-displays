#!/bin/bash

set -euo pipefail

plugin_dir=$(cd "$(dirname "$0")/.." && pwd)
cd "$plugin_dir"

# The manifest version is the newest CHANGELOG release.
release_version=$(sed -n 's/^## \[\([0-9][0-9.]*\)\].*/\1/p' CHANGELOG.md | head -1)
[[ -n $release_version ]] || { echo "CHANGELOG.md has no release heading" >&2; exit 1; }

jq -e --arg version "$release_version" '
  .schemaVersion == 1 and
  .id == "io.github.dragosol.better-displays-pro" and
  .name == "Better Displays Pro" and
  .version == $version and
  .author == "dragosol" and
  .license == "MIT" and
  .barWidget.displayName == "Better Displays Pro" and
  (has("omarchy") | not)
' manifest.json >/dev/null

test -s README.md
test -s LICENSE
test -s CHANGELOG.md
test -s SECURITY.md
test -s THIRD_PARTY_NOTICES.md
test -x scripts/verify-release

rg -qi 'omarchy plugin add' README.md
rg -qi 'omarchy plugin remove io.github.dragosol.better-displays-pro' README.md
for section in '## Install' '## Usage' '## Configure' '## Remove'; do
  rg -qF "$section" README.md || { echo "README is missing $section" >&2; exit 1; }
done
rg -qi 'unsandboxed' README.md
rg -q '\.local/state/omarchy/displays/layout\.json' README.md
rg -q 'Copyright \(c\) David Heinemeier Hansson' LICENSE
rg -q 'vuhungthang' LICENSE THIRD_PARTY_NOTICES.md
rg -q 'from EDID' README.md
test -s edid-modes-lib.sh
if rg -q 'preview\.png' README.md; then test -s preview.png; fi

# A screen mode change can recreate the per-screen panel. Recovering only the
# countdown would leave its new layoutPreview empty, so recovery must also
# rebuild the geometry from the applied Hyprland monitor state.
rg -q 'function recoverDisplayConfirmation' Panel.qml
rg -q 'Qt\.callLater\(root\.refitDisplayLayout\)' Panel.qml
rg -Fq 'function revert(): string' Panel.qml
rg -q '"revert-pending"' Panel.qml
rg -q 'pendingTransactionProc\.launch\(' Panel.qml
rg -q 'function ownsDisplayIpc' Model.js
rg -q 'enabled: root\.ownsDisplayIpc' Panel.qml
rg -q 'omarchy shell omarchy.monitor revert' README.md

for fixture in tests/fixtures/monitors/*.json; do
  jq -e 'type == "array" and length > 0 and all(.[]; (.name | type == "string" and test("^[A-Za-z0-9._-]+$"))
    and (.availableModes | type == "array"))' "$fixture" >/dev/null \
    || { echo "invalid monitor fixture: $fixture" >&2; exit 1; }
done

test -s docs/hyprland-topology-contract.md
test -s docs/acceptance-matrix.md
test -s IdentifyOverlay.qml
test -s DisplayConfirmationOverlay.qml
rg -q 'DisplayConfirmationOverlay' Panel.qml
rg -q 'keepRequested' DisplayConfirmationOverlay.qml
rg -q 'revertRequested' DisplayConfirmationOverlay.qml
if rg -q 'ExpandableSection' --glob '*.qml' .; then
  echo "the wide panel must not reintroduce collapsible sections" >&2
  exit 1
fi
if rg -q 'keepEnabled' DisplayConfirmationOverlay.qml Panel.qml; then
  echo "display confirmation references removed keepEnabled property" >&2
  exit 1
fi
rg -q 'schema-v2' README.md
rg -q 'Pass \(automated' docs/acceptance-matrix.md

if find . -type l -print -quit | grep -q .; then
  echo "release package must not contain symlinks" >&2
  exit 1
fi

test -s I18n.js
test -s PluginTranslations.qml
test -s ShellTranslations.qml
test -s i18n/en.json
if [[ -d i18n/.parts ]]; then
  echo "release package must not ship i18n/.parts" >&2
  exit 1
fi

rg -q 'Commons\.Translations' ShellTranslations.qml
rg -q 'PluginTranslations' Panel.qml
rg -q 'Qt\.resolvedUrl\("i18n"\)' Panel.qml

for qml_file in *.qml; do
  [[ $qml_file == "ShellTranslations.qml" ]] && continue
  if rg -q 'Commons\.(Translations|I18n)' "$qml_file"; then
    echo "$qml_file must not reference Commons.Translations or Commons.I18n directly" >&2
    exit 1
  fi
done

for catalog in i18n/*.json; do
  jq -e '
    type == "object" and length > 0 and
    (to_entries | all(
      (.key | type == "string" and test("^[a-z][A-Za-z0-9_.]*$")) and
      (
        (.value | type == "string" and length > 0) or
        (.value | type == "object" and (.other | type == "string" and length > 0) and
          (to_entries | all((.key | IN("zero", "one", "two", "few", "many", "other")) and (.value | type == "string" and length > 0))))
      )
    ))
  ' "$catalog" >/dev/null || { echo "invalid i18n catalog: $catalog" >&2; exit 1; }
done

node -e '
  const fs = require("node:fs");
  const path = require("node:path");
  const en = JSON.parse(fs.readFileSync("i18n/en.json", "utf8"));
  const enKeys = Object.keys(en);
  function placeholders(val) {
    const texts = typeof val === "string" ? [val] : Object.values(val);
    const set = new Set();
    for (const t of texts) {
      for (const m of String(t).matchAll(/%([1-9]\d*)/g)) set.add(m[1]);
    }
    return [...set].sort().join(",");
  }
  for (const file of fs.readdirSync("i18n").filter(f => f.endsWith(".json") && f !== "en.json")) {
    const data = JSON.parse(fs.readFileSync(path.join("i18n", file), "utf8"));
    for (const k of Object.keys(data)) {
      if (!(k in en)) throw new Error(`${file} has unknown key ${k}`);
      if (placeholders(data[k]) !== placeholders(en[k])) {
        throw new Error(`${file} placeholder mismatch for key ${k}`);
      }
    }
  }
'

echo "release package tests passed"
