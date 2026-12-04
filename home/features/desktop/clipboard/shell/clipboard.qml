import QtQuick
import Quickshell
import Quickshell.Io
import qs.clipboard
import qs.clipboard.core
import qs.clipboard.overlays

Scope {
    id: root

    property var pendingCallback: null

    IpcHandler {
        target: "clipboard"

        function toggle(): void {
            if (ClipboardState.open)
                ClipboardState.close();
            else
                root.withCursorScreen(function (screen) { ClipboardState.openOn(String(screen ? screen.name || "" : "")); });
        }

        function open(): void {
            root.withCursorScreen(function (screen) { ClipboardState.openOn(String(screen ? screen.name || "" : "")); });
        }

        function close(): void {
            ClipboardState.close();
        }

        function refresh(): void {
            ClipboardService.refresh();
        }

        function search(text: string): void {
            ClipboardState.setQuery(text);
        }

        function setMode(mode: string): void {
            ClipboardState.setMode(mode);
        }

        function setCategory(category: string): void {
            ClipboardState.setCategory(category);
        }

        function activate(id: int): void {
            ClipboardState.activateRequested(id);
        }

        function pin(id: int, pinned: bool): void {
            ClipboardService.pin(id, pinned);
        }

        function remove(id: int): void {
            ClipboardService.remove(id);
        }

        function state(): string {
            return JSON.stringify({
                revealed: ClipboardState.open,
                screenName: ClipboardState.screenName,
                query: ClipboardState.query,
                category: ClipboardState.category,
                entries: ClipboardService.entries.length,
                counts: ClipboardService.counts,
                backendOk: ClipboardService.backendOk,
                pausedFor: ClipboardService.pausedFor,
                previousWindow: ClipboardState.previousWindow,
                previousApp: ClipboardState.previousApp,
                lastPaste: ClipboardState.lastPaste,
                lastCommand: ClipboardService.lastCommand,
                lastResponse: ClipboardService.lastResponse,
                lastError: ClipboardService.lastError
            });
        }
    }

    Process {
        id: cursorProc
        command: ["hyprctl", "cursorpos"]
        stdout: StdioCollector {
            onStreamFinished: function () { root.finishCursor(text); }
        }
    }

    Timer {
        id: cursorFallback
        interval: 300
        onTriggered: function () { root.finishCursor(""); }
    }

    // Remember where the user was typing before the panel grabbed focus.
    Process {
        id: activeWindowProc
        command: ["hyprctl", "-j", "activewindow"]
        stdout: StdioCollector {
            onStreamFinished: function () { root.finishActiveWindow(text); }
        }
        stderr: StdioCollector { }
    }

    Timer {
        id: activeWindowFallback
        interval: 300
        onTriggered: function () { root.finishActiveWindow(""); }
    }

    Variants {
        model: Quickshell.screens
        delegate: Component {
            ClipboardWindow { targetScreen: modelData }
        }
    }

    function withCursorScreen(callback) {
        root.pendingCallback = callback;
        activeWindowFallback.restart();
        activeWindowProc.running = false;
        activeWindowProc.running = true;
        cursorFallback.restart();
        cursorProc.running = false;
        cursorProc.running = true;
    }

    function finishActiveWindow(text) {
        if (activeWindowFallback.running)
            activeWindowFallback.stop();
        var address = "";
        var app = "";
        try {
            var info = JSON.parse(String(text || ""));
            var cls = String(info.class || info.initialClass || "").toLowerCase();
            app = cls;
            if (cls.indexOf("quickshell") < 0)
                address = String(info.address || "");
        } catch (e) {
            address = "";
        }
        ClipboardState.previousWindow = address === "0x0" ? "" : address;
        ClipboardState.previousApp = app;
    }

    function finishCursor(text) {
        if (cursorFallback.running)
            cursorFallback.stop();
        var values = String(text || "").split(",");
        var x = Number(values[0]);
        var y = Number(values[1]);
        var screen = null;
        if (isFinite(x) && isFinite(y))
            screen = root.screenAt(x, y);
        if (!screen && Quickshell.screens.length > 0)
            screen = Quickshell.screens[0];
        var callback = root.pendingCallback;
        root.pendingCallback = null;
        if (callback)
            callback(screen);
    }

    function screenAt(x, y) {
        var screens = Quickshell.screens || [];
        for (var i = 0; i < screens.length; i++) {
            var screen = screens[i];
            var sx = Number(screen.x) || 0;
            var sy = Number(screen.y) || 0;
            if (x >= sx && x < sx + (Number(screen.width) || 0) && y >= sy && y < sy + (Number(screen.height) || 0))
                return screen;
        }
        return null;
    }
}
