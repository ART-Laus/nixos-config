import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.components
import qs.config
import qs.orbis

// Minimal standalone host. OrbisHub owns the per-screen donut windows and the
// orbisHub IPC target. The pill is a demo shortcut: it collects a context
// (clipboard files/URL or recent Thunar selection) with the backend, then
// opens the donut at the cursor without depending on IPC config names.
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
            anchors.centerIn: parent

            Pill {
                id: trigger
                active: OrbisState.open
                tooltip: quickProc.running ? "Collecting selection…" : "Open Orbis"

                Text {
                    color: Theme.text
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize
                    text: "󰆓  Orbis"
                }

                onClicked: {
                    if (!quickProc.running)
                        quickProc.running = true;
                }
            }
        }
    }

    Process {
        id: quickProc
        command: [Theme.orbisHubBackend, "quick", "--out", Theme.orbisContextPath]
        stderr: StdioCollector { }

        onExited: function (code, status) {
            if (code === 0)
                hub.openAtCursor();
        }
    }

    OrbisHub { id: hub }
}
