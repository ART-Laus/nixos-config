import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.config
import qs.music

// Minimal standalone host. IslandCenter owns its player and library popups and
// anchors them to the pill it creates, so the host only has to place it.
ShellRoot {
    PanelWindow {
        id: bar

        anchors.top: true
        anchors.left: true
        anchors.right: true
        margins.top: Settings.topMargin
        implicitHeight: Settings.barHeight + 16
        color: "transparent"
        focusable: false
        aboveWindows: true
        exclusiveZone: 0
        surfaceFormat.opaque: false

        IslandCenter {
            anchors.centerIn: parent
        }
    }
}
