import QtQuick
import QtTest
import "../" as Plugin

Item {
    id: root
    width: 400
    height: 100

    Plugin.PluginTranslations {
        id: strings
        directory: Qt.resolvedUrl("../i18n")
    }

    TestCase {
        name: "Omarchy40Fallback"
        when: windowShown

        function test_plugin_translations_falls_back_to_english() {
            compare(strings.available, false)
            compare(strings.language, "en")
            compare(strings.formatLocale, "en-US")
            compare(strings.t("panel.title", "Displays"), "Displays")
            compare(strings.t("missing.key"), "missing.key")
            compare(strings.tn("arrange.subtitle", 2, "%1 displays").arg(strings.formatNumber(2)), "2 displays")
            compare(strings.formatNumber(59.94, 2), "59.94")
        }

        function test_display_layout_tile_compiles_without_shell_i18n() {
            const component = Qt.createComponent(Qt.resolvedUrl("../DisplayLayoutTile.qml"))
            if (component.status === Component.Loading) {
                tryCompare(component, "status", Component.Ready, 5000)
            }
            compare(component.status, Component.Ready, component.errorString())
            compare(component.errorString(), "")
        }
    }
}
