import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.config
import qs.notifications

// Minimal standalone host: one top-left pill, one popup with the inbox.
// The real Project Orpheus bar embeds NotificationPill in its own row; this
// file only exists so the component can be run and reviewed in isolation.
ShellRoot {
    PanelWindow {
        id: bar

        anchors.top: true
        anchors.left: true
        anchors.right: true
        margins.top: Settings.topMargin
        implicitHeight: Settings.pillHeight + 16
        color: "transparent"
        focusable: false
        aboveWindows: true
        exclusiveZone: 0
        surfaceFormat.opaque: false

        Row {
            anchors.left: parent.left
            anchors.leftMargin: Settings.sideMargin
            anchors.verticalCenter: parent.verticalCenter
            spacing: Settings.sectionSpacing

            NotificationPill { id: notificationPill }
        }
    }

    PopupWindow {
        id: notificationPopup

        implicitWidth: 520
        implicitHeight: 620
        color: "transparent"
        grabFocus: true
        surfaceFormat.opaque: false
        visible: UIState.activePopup === "notificationCenter"
        anchor.item: notificationPill
        anchor.edges: Edges.Top | Edges.Left
        anchor.gravity: Edges.Bottom | Edges.Left
        anchor.adjustment: PopupAdjustment.SlideX | PopupAdjustment.FlipY
        anchor.margins.top: 8
        mask: Region { item: notificationContent; radius: Settings.popupRadius }
        BackgroundEffect.blurRegion: Region { item: notificationContent; radius: Settings.popupRadius }
        onClosed: UIState.close("notificationCenter")

        NotificationCenterPopup {
            id: notificationContent
            anchors.fill: parent
            onRequestClose: UIState.close("notificationCenter")
        }
    }

    Component.onCompleted: UIState.barWindow = bar
}
