import QtQuick
import Quickshell
import qs.clipboard

// Minimal standalone host. The Clipboard scope owns its per-screen windows,
// cursor lookup and `clipboard` IPC handler.
ShellRoot {
    Clipboard {}
}
