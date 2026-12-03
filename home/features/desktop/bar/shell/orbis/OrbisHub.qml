import QtQuick
import Quickshell
import Quickshell.Io
import qs.config
import qs.orbis

// Root of the Orbis donut inside the single bar Quickshell instance.
// Thunar opens it through `qs ipc -c bar call orbisHub open`; every monitor
// gets an OrbisWindow, but only the one under the cursor becomes active.
Scope {
    id: root

    property var pendingCallback: null

    IpcHandler {
        target: "orbisHub"

        function open(): void {
            root.openAtCursor();
        }

        function close(): void {
            OrbisState.close();
        }

        function toggle(): void {
            if (OrbisState.open)
                OrbisState.close();
            else
                root.openAtCursor();
        }

        function refresh(): void {
            if (OrbisState.open)
                OrbisState.reload();
        }

        function state(): string {
            return JSON.stringify({
                open: OrbisState.open,
                screenName: OrbisState.screenName,
                profile: OrbisState.profile,
                face: OrbisState.face,
                busy: OrbisState.busy,
                status: OrbisState.status,
                progress: OrbisState.progress,
                hover: OrbisState.hoverIndex,
                actions: OrbisState.actions.length,
                notice: OrbisState.notice
            });
        }
    }

    Process {
        id: cursorProc
        command: [OrbisState.hyprctl, "cursorpos"]
        stdout: StdioCollector {
            onStreamFinished: function () { root.finishCursor(text); }
        }
        stderr: StdioCollector { }
    }

    Timer {
        id: cursorFallback
        interval: 350
        repeat: false
        onTriggered: function () { root.finishCursor(""); }
    }

    Variants {
        model: Quickshell.screens
        delegate: Component {
            OrbisWindow { targetScreen: modelData }
        }
    }

    function openAtCursor() {
        if (cursorProc.running)
            cursorProc.signal(15);
        pendingCallback = true;
        cursorFallback.restart();
        cursorProc.running = false;
        cursorProc.running = true;
    }

    function finishCursor(text) {
        if (cursorFallback.running)
            cursorFallback.stop();
        if (!pendingCallback)
            return;
        pendingCallback = false;

        var values = String(text || "").split(",");
        var x = Number(values[0]);
        var y = Number(values[1]);
        var screen = null;
        if (isFinite(x) && isFinite(y))
            screen = root.screenAt(x, y);
        if (!screen && Quickshell.screens.length > 0)
            screen = Quickshell.screens[0];
        if (!screen)
            return;

        var sx = Number(screen.x) || 0;
        var sy = Number(screen.y) || 0;
        var localX = isFinite(x) ? x - sx : (Number(screen.width) || 0) / 2;
        var localY = isFinite(y) ? y - sy : (Number(screen.height) || 0) / 2;
        OrbisState.openOn(
            String(screen.name || ""),
            localX,
            localY,
            Number(screen.width) || 0,
            Number(screen.height) || 0
        );
    }

    function screenAt(x, y) {
        var screens = Quickshell.screens || [];
        for (var i = 0; i < screens.length; i++) {
            var screen = screens[i];
            var sx = Number(screen.x) || 0;
            var sy = Number(screen.y) || 0;
            if (x >= sx && x < sx + (Number(screen.width) || 0)
                    && y >= sy && y < sy + (Number(screen.height) || 0))
                return screen;
        }
        return null;
    }
}
