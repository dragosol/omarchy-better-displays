import QtQuick
import qs.Commons as Commons

// The only file that touches Omarchy's translation API (Commons.Translations
// and Commons.I18n). PluginTranslations loads it lazily so the plugin still
// loads, in English, on an Omarchy that does not ship them.
QtObject {
  id: bridge

  property var directory: ""

  readonly property string language: translations.language
  readonly property var strings: translations.strings
  readonly property string formatLocale: Commons.I18n.formatLocale

  property Commons.Translations translations: Commons.Translations {
    directory: bridge.directory
  }

  function t(key, fallback) { return translations.t(key, fallback) }
  function tn(key, count, fallback) { return translations.tn(key, count, fallback) }
  function formatNumber(value, decimals) { return Commons.I18n.formatNumber(value, decimals) }
}
