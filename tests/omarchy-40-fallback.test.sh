#!/bin/bash

set -euo pipefail

plugin_dir=$(cd "$(dirname "$0")/.." && pwd)
shell_dir="${OMARCHY_PATH:-/usr/share/omarchy}/shell"
runner="${QMLTESTRUNNER_BIN:-}"
if [[ -z $runner ]]; then
  if [[ -x /usr/lib/qt6/bin/qmltestrunner ]]; then
    runner=/usr/lib/qt6/bin/qmltestrunner
  else
    runner=qmltestrunner
  fi
fi

tmp_root=$(mktemp -d)
trap 'rm -rf "$tmp_root"' EXIT

mkdir -p \
  "$tmp_root/qs/Commons" \
  "$tmp_root/qs/Ui" \
  "$tmp_root/Quickshell/Io" \
  "$tmp_root/Quickshell/Hyprland" \
  "$tmp_root/Quickshell/Wayland" \
  "$tmp_root/Quickshell/Widgets" \
  "$tmp_root/Quickshell/Services/Pipewire"

# Minimal Quickshell stubs so QML components can compile offscreen under qmltestrunner.
cat > "$tmp_root/Quickshell/qmldir" <<'EOF'
module Quickshell
singleton Quickshell 1.0 Quickshell.qml
singleton ExclusionMode 1.0 ExclusionMode.qml
PanelWindow 1.0 PanelWindow.qml
PopupWindow 1.0 PopupWindow.qml
Region 1.0 Region.qml
Variants 1.0 Variants.qml
LazyLoader 1.0 LazyLoader.qml
Scope 1.0 Scope.qml
Singleton 1.0 Singleton.qml
TransformWatcher 1.0 TransformWatcher.qml
EOF
cat > "$tmp_root/Quickshell/Quickshell.qml" <<'EOF'
pragma Singleton
import QtQuick
QtObject {
  property var screens: []
  function env(name) { return "" }
  function execDetached(cmd) {}
}
EOF
cat > "$tmp_root/Quickshell/ExclusionMode.qml" <<'EOF'
pragma Singleton
import QtQuick
QtObject { enum Mode { Ignore, Normal, Auto } }
EOF
cat > "$tmp_root/Quickshell/Singleton.qml" <<'EOF'
import QtQuick
QtObject { default property list<QtObject> data }
EOF
cat > "$tmp_root/Quickshell/PanelAnchors.qml" <<'EOF'
import QtQuick
QtObject { property bool top: false; property bool bottom: false; property bool left: false; property bool right: false }
EOF
cat > "$tmp_root/Quickshell/PanelMargins.qml" <<'EOF'
import QtQuick
QtObject { property real top: 0; property real bottom: 0; property real left: 0; property real right: 0 }
EOF
cat > "$tmp_root/Quickshell/PanelWindow.qml" <<'EOF'
import QtQuick
QtObject {
  property var screen: null
  property bool visible: false
  property bool backingWindowVisible: false
  property bool focusable: false
  property real width: 1280
  property real height: 720
  property PanelAnchors anchors: PanelAnchors {}
  property PanelMargins margins: PanelMargins {}
  property color color: "transparent"
  property int exclusionMode: 0
  property var mask: null
  property int surfaceFormat: 0
  property var contentItem: Item {}
  default property alias data: contentItemObj.data
  property Item _dataHost: Item { id: contentItemObj }
}
EOF
cat > "$tmp_root/Quickshell/PopupWindow.qml" <<'EOF'
import QtQuick
Item {
  property var anchor: QtObject { property var item: null; property var rect: Qt.rect(0,0,0,0); property int edges: 0; property int gravity: 0 }
  property color color: "transparent"
  property bool grabFocus: false
}
EOF
cat > "$tmp_root/Quickshell/Region.qml" <<'EOF'
import QtQuick
QtObject { property var item: null; property int intersection: 0; property real width: 0; property real height: 0 }
EOF
cat > "$tmp_root/Quickshell/TransformWatcher.qml" <<'EOF'
import QtQuick
QtObject { property var a: null; property var b: null; property var transform: null }
EOF
cat > "$tmp_root/Quickshell/Variants.qml" <<'EOF'
import QtQuick
Repeater {}
EOF
cat > "$tmp_root/Quickshell/LazyLoader.qml" <<'EOF'
import QtQuick
Loader {}
EOF
cat > "$tmp_root/Quickshell/Scope.qml" <<'EOF'
import QtQuick
Item {}
EOF

cat > "$tmp_root/Quickshell/Io/qmldir" <<'EOF'
module Quickshell.Io
Process 1.0 Process.qml
FileView 1.0 FileView.qml
IpcHandler 1.0 IpcHandler.qml
Socket 1.0 Socket.qml
StdioCollector 1.0 StdioCollector.qml
SplitParser 1.0 SplitParser.qml
EOF
cat > "$tmp_root/Quickshell/Io/Process.qml" <<'EOF'
import QtQuick
Item {
  property var command: []
  property bool running: false
  property bool stdinEnabled: false
  property var environment: ({})
  property bool clearEnvironment: false
  property string workingDirectory: ""
  property var stdout: null
  property var stderr: null
  signal exited(int exitCode, int exitStatus)
  function write(data) {}
  function signal(sig) {}
}
EOF
cat > "$tmp_root/Quickshell/Io/FileView.qml" <<'EOF'
import QtQuick
Item {
  property string path: ""
  property bool watchChanges: false
  property bool blockLoading: false
  property bool preload: false
  property bool printErrors: true
  signal loaded()
  signal fileChanged()
  signal loadFailed(int error)
  function text() { return "" }
  function reload() {}
  function setText(t) {}
}
EOF
cat > "$tmp_root/Quickshell/Io/IpcHandler.qml" <<'EOF'
import QtQuick
QtObject { property string target: ""; property bool enabled: true }
EOF
cat > "$tmp_root/Quickshell/Io/Socket.qml" <<'EOF'
import QtQuick
Item { property string path: ""; property bool connected: false; property var parser: null; function write(d) {} }
EOF
cat > "$tmp_root/Quickshell/Io/StdioCollector.qml" <<'EOF'
import QtQuick
QtObject { property string text: ""; property bool waitForEnd: false; signal streamFinished() }
EOF
cat > "$tmp_root/Quickshell/Io/SplitParser.qml" <<'EOF'
import QtQuick
QtObject { signal read(string data) }
EOF

cat > "$tmp_root/Quickshell/Hyprland/qmldir" <<'EOF'
module Quickshell.Hyprland
singleton Hyprland 1.0 Hyprland.qml
HyprlandFocusGrab 1.0 HyprlandFocusGrab.qml
GlobalShortcut 1.0 GlobalShortcut.qml
EOF
cat > "$tmp_root/Quickshell/Hyprland/Hyprland.qml" <<'EOF'
pragma Singleton
import QtQuick
QtObject {
  property var monitors: QtObject { property var values: [] }
  property var workspaces: QtObject { property var values: [] }
  property var focusedMonitor: null
  property var focusedWorkspace: null
  signal rawEvent(var event)
  function dispatch(cmd) {}
  function refreshMonitors() {}
  function refreshWorkspaces() {}
}
EOF
cat > "$tmp_root/Quickshell/Hyprland/HyprlandFocusGrab.qml" <<'EOF'
import QtQuick
Item { property bool active: false; property var windows: []; signal cleared() }
EOF
cat > "$tmp_root/Quickshell/Hyprland/GlobalShortcut.qml" <<'EOF'
import QtQuick
Item { property string name: ""; property string description: ""; signal pressed(); signal released() }
EOF

cat > "$tmp_root/Quickshell/Wayland/qmldir" <<'EOF'
module Quickshell.Wayland
singleton WlrLayershell 1.0 WlrLayershell.qml
singleton WlrLayer 1.0 WlrLayer.qml
singleton WlrKeyboardFocus 1.0 WlrKeyboardFocus.qml
EOF
cat > "$tmp_root/Quickshell/Wayland/WlrLayershell.qml" <<'EOF'
pragma Singleton
import QtQuick
QtObject {
  function qmlAttachedProperties(obj) {
    return Qt.createQmlObject('import QtQuick; QtObject { property string namespace: ""; property int layer: 0; property int keyboardFocus: 0 }', obj)
  }
}
EOF
cat > "$tmp_root/Quickshell/Wayland/WlrLayer.qml" <<'EOF'
pragma Singleton
import QtQuick
QtObject { enum Layer { Background, Bottom, Top, Overlay } }
EOF
cat > "$tmp_root/Quickshell/Wayland/WlrKeyboardFocus.qml" <<'EOF'
pragma Singleton
import QtQuick
QtObject { enum Focus { None, Exclusive, OnDemand } }
EOF

cat > "$tmp_root/Quickshell/Widgets/qmldir" <<'EOF'
module Quickshell.Widgets
ClippingRectangle 1.0 ClippingRectangle.qml
IconImage 1.0 IconImage.qml
EOF
cat > "$tmp_root/Quickshell/Widgets/ClippingRectangle.qml" <<'EOF'
import QtQuick
Rectangle { property real topLeftRadius: 0; property real topRightRadius: 0; property real bottomLeftRadius: 0; property real bottomRightRadius: 0 }
EOF
cat > "$tmp_root/Quickshell/Widgets/IconImage.qml" <<'EOF'
import QtQuick
Image {}
EOF

cat > "$tmp_root/Quickshell/Services/Pipewire/qmldir" <<'EOF'
module Quickshell.Services.Pipewire
singleton Pipewire 1.0 Pipewire.qml
EOF
cat > "$tmp_root/Quickshell/Services/Pipewire/Pipewire.qml" <<'EOF'
pragma Singleton
import QtQuick
QtObject { property var nodes: QtObject { property var values: [] } }
EOF

# Simulate an Omarchy 4.0 shell tree: qs.Commons without Translations.qml or I18n.qml.
cp -a "$shell_dir/Commons/." "$tmp_root/qs/Commons/"
rm -f "$tmp_root/qs/Commons/I18n.qml" "$tmp_root/qs/Commons/Translations.qml"
grep -v -E '^(singleton I18n|Translations) ' "$shell_dir/Commons/qmldir" > "$tmp_root/qs/Commons/qmldir"
sed -i 's/I18n\.rightToLeft/false/g' "$tmp_root/qs/Commons/Util.qml"

cp -a "$shell_dir/Ui/." "$tmp_root/qs/Ui/"
sed -i 's/Commons\.I18n\.rightToLeft/false/g' "$tmp_root/qs/Ui/"*.qml

QML2_IMPORT_PATH="$tmp_root${QML2_IMPORT_PATH:+:$QML2_IMPORT_PATH}" \
  QML_IMPORT_PATH="$tmp_root${QML_IMPORT_PATH:+:$QML_IMPORT_PATH}" \
  "$runner" -platform offscreen -import "$tmp_root" -input "$plugin_dir/tests/tst_omarchy_40_fallback.qml"

# Verify the real plugin QML files lint cleanly against Omarchy 4.0 (no Commons.Translations / Commons.I18n).
qmllint -I "$tmp_root" \
  "$plugin_dir/PluginTranslations.qml" \
  "$plugin_dir/DisplayConfirmationOverlay.qml" \
  "$plugin_dir/DisplayLayoutTile.qml" \
  "$plugin_dir/FullScreenArrangement.qml" \
  "$plugin_dir/IdentifyOverlay.qml" \
  "$plugin_dir/Panel.qml"

# Compile Panel.qml and all 4 overlays offscreen in qmltestrunner (stripping only
# C++-only WlrLayershell attached properties in the temp copy).
mkdir -p "$tmp_root/plugin"
cp -a "$plugin_dir/"*.qml "$plugin_dir/"*.js "$plugin_dir/i18n" "$tmp_root/plugin/"
sed -i -E '/WlrLayershell\./d; /^\s*[?:]\s*(\(?focusPrimed|WlrKeyboardFocus\.)/d' \
  "$tmp_root/qs/Ui/KeyboardPanel.qml" \
  "$tmp_root/plugin/DisplayConfirmationOverlay.qml" \
  "$tmp_root/plugin/FullScreenArrangement.qml" \
  "$tmp_root/plugin/IdentifyOverlay.qml"

cat > "$tmp_root/plugin/tst_compile.qml" <<'EOF'
import QtQuick
import QtTest

Item {
  width: 400; height: 100
  TestCase {
    name: "Omarchy40Compile"
    when: windowShown
    function test_all_components_ready() {
      const files = [
        "PluginTranslations.qml",
        "Panel.qml",
        "DisplayConfirmationOverlay.qml",
        "DisplayLayoutTile.qml",
        "FullScreenArrangement.qml",
        "IdentifyOverlay.qml"
      ]
      for (const file of files) {
        const component = Qt.createComponent(Qt.resolvedUrl(file))
        if (component.status === Component.Loading) {
          tryCompare(component, "status", Component.Ready, 5000)
        }
        compare(component.status, Component.Ready, file + " failed: " + component.errorString())
        compare(component.errorString(), "", file + " errors: " + component.errorString())
      }
    }
  }
}
EOF

QML2_IMPORT_PATH="$tmp_root${QML2_IMPORT_PATH:+:$QML2_IMPORT_PATH}" \
  QML_IMPORT_PATH="$tmp_root${QML_IMPORT_PATH:+:$QML_IMPORT_PATH}" \
  "$runner" -platform offscreen -import "$tmp_root" -input "$tmp_root/plugin/tst_compile.qml"
