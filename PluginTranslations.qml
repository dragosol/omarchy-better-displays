import QtQuick
import "I18n.js" as PluginI18n

// Translations that degrade to English. The Omarchy translation API lives
// behind ShellTranslations.qml; when it cannot load, every lookup answers
// with the caller's English fallback.
Item {
  id: root
  visible: false
  width: 0
  height: 0

  property var directory: ""

  readonly property bool available: loader.status === Loader.Ready && loader.item !== null
  readonly property var bridge: available ? loader.item : null
  readonly property string language: bridge ? bridge.language : "en"
  readonly property var strings: bridge ? bridge.strings : ({})
  readonly property string formatLocale: bridge ? bridge.formatLocale : "en-US"

  onDirectoryChanged: if (bridge) bridge.directory = directory

  function t(key, fallback) {
    if (!bridge) return fallback !== undefined ? fallback : key
    return bridge.t(key, fallback)
  }

  function tn(key, count, fallback) {
    if (!bridge) return fallback !== undefined ? fallback : key
    return bridge.tn(key, count, fallback)
  }

  function formatNumber(value, decimals) {
    if (!bridge) return PluginI18n.defaultFormatNumber(value, decimals)
    return bridge.formatNumber(value, decimals)
  }

  Loader {
    id: loader
    active: true
    asynchronous: false
    source: Qt.resolvedUrl("ShellTranslations.qml")
    onLoaded: {
      var loaded = item
      if (loaded) loaded.directory = root.directory
    }
  }
}
