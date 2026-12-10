import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Ui
import qs.Commons
import qs.Commons as Commons
import "I18n.js" as PluginI18n

PanelWindow {
  id: overlay

  required property var controller
  required property var targetScreen
  required property color foreground
  required property color urgent
  required property string fontFamily
  required property var strings
  property alias canvasItem: arrangementCanvas

  signal closeRequested()

  function fmtNum(value, decimals) {
    return overlay.strings && typeof overlay.strings.formatNumber === "function"
      ? overlay.strings.formatNumber(value, decimals)
      : PluginI18n.defaultFormatNumber(value, decimals)
  }

  visible: controller.expandedLayoutOpen && !controller.layoutConfirmationPending
  screen: targetScreen
  color: "transparent"
  exclusionMode: ExclusionMode.Ignore
  anchors { top: true; bottom: true; left: true; right: true }

  WlrLayershell.namespace: "omarchy-monitor-arrangement"
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: visible
    ? WlrKeyboardFocus.Exclusive
    : WlrKeyboardFocus.None

  onVisibleChanged: if (visible) {
    Qt.callLater(function() {
      keyCatcher.forceActiveFocus()
      controller.refitDisplayLayout()
    })
  }

  Rectangle {
    anchors.fill: parent
    color: Qt.rgba(0, 0, 0, 0.78)

    MouseArea {
      anchors.fill: parent
      onClicked: overlay.closeRequested()
    }
  }

  BorderSurface {
    id: workspace
    anchors.fill: parent
    anchors.margins: Style.space(24)
    color: Commons.Color.popups.background
    borderSpec: Border.surfaceSpec("popups", "border", Commons.Color.popups.border,
                                   Math.max(1, Style.space(2)))
    radius: Style.cornerRadius

    MouseArea { anchors.fill: parent; onClicked: {} }

    Item {
      id: keyCatcher
      anchors.fill: parent
      anchors.margins: Style.space(20)
      focus: true

      Keys.onPressed: function(event) {
        if (event.key === Qt.Key_Escape) {
          overlay.closeRequested()
          event.accepted = true
        } else if (event.key >= Qt.Key_0 && event.key <= Qt.Key_9) {
          controller.toggleWorkspaceForSelected(
            event.key === Qt.Key_0 ? 10 : event.key - Qt.Key_0)
          event.accepted = true
        } else if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
          var backwards = event.key === Qt.Key_Backtab
            || (event.modifiers & Qt.ShiftModifier)
          controller.selectAdjacentDisplay(backwards ? -1 : 1)
          event.accepted = true
        } else if (event.key === Qt.Key_Left) {
          controller.nudgeSelectedDisplay(-1, 0)
          event.accepted = true
        } else if (event.key === Qt.Key_Right) {
          controller.nudgeSelectedDisplay(1, 0)
          event.accepted = true
        } else if (event.key === Qt.Key_Up) {
          controller.nudgeSelectedDisplay(0, -1)
          event.accepted = true
        } else if (event.key === Qt.Key_Down) {
          controller.nudgeSelectedDisplay(0, 1)
          event.accepted = true
        }
      }

      Item {
        id: header
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: Style.space(54)

        Column {
          anchors.left: parent.left
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(2)

          Text {
            text: overlay.strings.t("arrange.title", "Arrange Displays")
            textFormat: Text.PlainText
            color: overlay.foreground
            font.family: overlay.fontFamily
            font.pixelSize: Style.font.title
            font.bold: true
          }

          Text {
            text: overlay.strings.tn(
              "arrange.subtitle",
              controller.enabledDisplayCount,
              "%1 displays · Drag each one to match your desk"
            ).arg(fmtNum(controller.enabledDisplayCount))
            textFormat: Text.PlainText
            color: Qt.darker(overlay.foreground, 1.35)
            font.family: overlay.fontFamily
            font.pixelSize: Style.font.caption
          }
        }

        Button {
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          text: overlay.strings.t("arrange.done", "Done")
          foreground: overlay.foreground
          fontFamily: overlay.fontFamily
          fontSize: Style.font.caption
          bordered: true
          onClicked: overlay.closeRequested()
        }
      }

      Item {
        id: workspacePicker
        anchors.top: header.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        height: Style.space(52)

        Column {
          anchors.left: parent.left
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(2)

          Text {
            text: overlay.strings.t("arrange.workspaces", "Workspaces")
            textFormat: Text.PlainText
            color: overlay.foreground
            font.family: overlay.fontFamily
            font.pixelSize: Style.font.bodySmall
            font.bold: true
          }

          Text {
            text: controller.selectedDisplay
              ? overlay.strings.t("arrange.assign_to", "Assign to %1")
                  .arg(controller.selectedDisplay.label)
              : overlay.strings.t("arrange.select_display", "Select a display")
            textFormat: Text.PlainText
            color: Qt.darker(overlay.foreground, 1.35)
            font.family: overlay.fontFamily
            font.pixelSize: Style.font.caption
          }
        }

        Row {
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.spacing.xs

          Repeater {
            model: controller.workspaceNumbers

            Button {
              required property int modelData

              width: Style.space(38)
              text: modelData === 10 ? "0" : String(modelData)
              tooltipText: modelData === 10
                ? overlay.strings.t("arrange.workspace_tooltip_ten",
                                    "Toggle workspace 10 (0 key) for the selected display")
                : overlay.strings.t("arrange.workspace_tooltip",
                                    "Toggle workspace %1 for the selected display")
                    .arg(fmtNum(modelData))
              selected: controller.workspaceOwner(modelData)
                === controller.selectedMonitorName
              enabled: controller.selectedDisplay && !controller.layoutApplying
                && !controller.layoutConfirmationPending
              foreground: overlay.foreground
              fontFamily: overlay.fontFamily
              fontSize: Style.font.caption
              horizontalPadding: Style.space(4)
              verticalPadding: Style.space(6)
              bordered: true
              onClicked: controller.toggleWorkspaceForSelected(modelData)
            }
          }
        }
      }

      BorderSurface {
        id: arrangementCanvas
        anchors.top: workspacePicker.bottom
        anchors.bottom: footer.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.topMargin: Style.space(12)
        anchors.bottomMargin: Style.space(12)
        clip: true
        radius: Style.cornerRadius
        color: Style.normalFillFor(overlay.foreground)
        borderSpec: Border.controlSpec("normal", overlay.foreground, Commons.Color.accent)

        onWidthChanged: if (overlay.visible) Qt.callLater(controller.refitDisplayLayout)
        onHeightChanged: if (overlay.visible) Qt.callLater(controller.refitDisplayLayout)

        Repeater {
          model: controller.layoutPreview

          DisplayLayoutTile {
            required property var modelData
            required property int index

            display: modelData
            tileIndex: index
            foreground: overlay.foreground
            fontFamily: overlay.fontFamily
            strings: overlay.strings
            workspaceNumbers: controller.workspacesForMonitor(modelData.name)
            selected: modelData.name === controller.selectedMonitorName
            hasCursor: controller.cursorActive
              && controller.focusSection === "arrangement"
              && controller.selectedIndex === index
            editing: controller.arrangementEditing
              && controller.focusSection === "arrangement"
              && controller.selectedIndex === index
            interactionEnabled: !controller.layoutConfirmationPending
              && !controller.layoutApplying
            onDragBegan: controller.beginDisplayDrag()
            onDragFinished: function(name, canvasX, canvasY) {
              controller.finishDisplayDrag(name, canvasX, canvasY)
            }
            onPointerSelected: {
              controller.cursorActive = true
              controller.focusSection = "arrangement"
              controller.selectedIndex = index
              if (dragStarted) controller.arrangementEditing = false
            }
            onMonitorSelected: controller.selectedMonitorName = modelData.name
          }
        }
      }

      Item {
        id: footer
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: Style.space(48)

        Text {
          anchors.left: parent.left
          anchors.right: actions.left
          anchors.rightMargin: Style.space(16)
          anchors.verticalCenter: parent.verticalCenter
          text: {
            if (controller.layoutConfirmationPending)
              return overlay.strings.tn(
                "arrange.footer_confirm",
                controller.layoutConfirmationSeconds,
                "Keep these display settings? Reverting in %1 seconds."
              ).arg(fmtNum(controller.layoutConfirmationSeconds))
            if (controller.layoutError !== "") return controller.layoutError
            return controller.layoutDirty
              ? overlay.strings.t("arrange.footer_dirty",
                                  "Display or workspace changes are ready — click Apply.")
              : overlay.strings.t("arrange.footer_hint",
                                  "Tab selects · 0–9 assigns workspaces · Arrow keys nudge · Drag to adjust")
          }
          textFormat: Text.PlainText
          color: controller.layoutError !== "" ? overlay.urgent : overlay.foreground
          font.family: overlay.fontFamily
          font.pixelSize: Style.font.bodySmall
          elide: Text.ElideRight
        }

        Row {
          id: actions
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.spacing.xs

          Button {
            width: Style.space(110)
            text: controller.layoutConfirmationPending
              ? (controller.layoutProcessAction === "revert"
                 ? overlay.strings.t("arrange.reverting", "Reverting…")
                 : overlay.strings.t("arrange.revert", "Revert"))
              : overlay.strings.t("arrange.reset", "Reset")
            enabled: !controller.layoutApplying
              && (controller.layoutConfirmationPending || controller.layoutDirty)
            foreground: overlay.foreground
            fontFamily: overlay.fontFamily
            fontSize: Style.font.caption
            bordered: true
            onClicked: controller.secondaryLayoutAction()
          }

          Button {
            width: Style.space(110)
            text: controller.layoutConfirmationPending
              ? (controller.layoutProcessAction === "keep"
                 ? overlay.strings.t("arrange.keeping", "Keeping…")
                 : overlay.strings.t("arrange.keep_countdown", "Keep (%1)")
                     .arg(fmtNum(controller.layoutConfirmationSeconds)))
              : (controller.layoutApplying
                 ? overlay.strings.t("arrange.applying", "Applying…")
                 : overlay.strings.t("arrange.apply", "Apply"))
            enabled: !controller.layoutApplying
              && (controller.layoutConfirmationPending || controller.layoutDirty)
            foreground: overlay.foreground
            fontFamily: overlay.fontFamily
            fontSize: Style.font.caption
            bordered: true
            onClicked: controller.primaryLayoutAction()
          }
        }
      }
    }
  }
}
