import QtQuick
import Quickshell
import qs.appcenter

// Minimal standalone host. AppCenter owns its per-screen windows, edge
// triggers and IPC handler, so loading the scope is enough.
ShellRoot {
    AppCenter {}
}
