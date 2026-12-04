pragma Singleton
import QtQuick
import Quickshell.Io
import qs.config

QtObject {
    id: root

    property var entries: []
    property var counts: ({ all: 0, pinned: 0, text: 0, images: 0, links: 0, unpinned: 0 })
    property var detailEntry: null
    property int pausedFor: 0
    property bool backendOk: false
    property string lastError: ""
    property string lastCommand: ""
    property string lastResponse: ""
    property var emojiFavorites: []
    property var kaomojiFavorites: []
    property bool favoritesLoaded: false

    property var queue: []
    property var pending: null

    signal listChanged()
    signal commandFinished(string cmd, var response)
    signal entryReceived(var entry)
    signal favoritesChanged(string name)

    function refresh() {
        root.send("list", [], function (res) { });
    }

    function send(cmd, args, callback) {
        root.queue.push({ cmd: cmd, args: args || [], callback: callback });
        root.pump();
    }

    function pump() {
        if (root.pending || ctl.running || root.queue.length === 0)
            return;
        root.pending = root.queue.shift();
        // Process.command is a QStringList: never hand it raw JS numbers/bools.
        var args = [];
        for (var i = 0; i < root.pending.args.length; i++)
            args.push(String(root.pending.args[i]));
        ctl.command = [Theme.clipboardCtl, String(root.pending.cmd)].concat(args);
        root.lastCommand = ctl.command.join(" ");
        root.lastResponse = "";
        commandTimeout.restart();
        // exec() replaces the command cleanly. Toggling `running` used to emit
        // a stale empty stream from the previous process, which was then
        // misread as a failed response for the new command.
        ctl.exec(ctl.command);
    }

    function finish(text) {
        if (!root.pending)
            return;
        commandTimeout.stop();
        var job = root.pending;
        root.pending = null;
        var raw = String(text || "");
        root.lastResponse = raw.trim().split("\n")[0] || "";
        var res = { ok: false, error: "no response" };
        try {
            var lines = raw.split("\n");
            for (var i = 0; i < lines.length; i++) {
                if (lines[i].trim().length === 0)
                    continue;
                var parsed = JSON.parse(lines[i]);
                if (parsed && typeof parsed === "object") {
                    res = parsed;
                    break;
                }
            }
        } catch (e) {
            res = { ok: false, error: "bad response" };
        }
        if (res.ok === false)
            console.warn("Verdant Clipboard command failed:", job.cmd, root.lastResponse);
        if (res.type === "list") {
            root.entries = res.entries || [];
            root.counts = res.counts || root.counts;
            root.pausedFor = Number(res.pausedFor) || 0;
            root.backendOk = true;
            root.lastError = "";
            root.listChanged();
        } else if (res.type === "entry") {
            root.detailEntry = res.entry || null;
            root.entryReceived(root.detailEntry);
        } else if (res.type === "favorites") {
            var name = String(res.name || "emoji");
            var values = Array.isArray(res.values) ? res.values.map(String) : [];
            if (name === "kaomoji")
                root.kaomojiFavorites = values;
            else
                root.emojiFavorites = values;
            root.favoritesChanged(name);
        } else if (res.type === "status") {
            root.counts = res.counts || root.counts;
            root.pausedFor = Number(res.pausedFor) || 0;
            root.backendOk = !!res.ok;
            if (res.ok)
                root.loadFavorites();
        } else if (res.ok === false) {
            root.lastError = String(res.error || "error");
        }
        root.commandFinished(String(job.cmd), res);
        if (job.callback)
            job.callback(res);
        root.pump();
    }

    function restore(id, callback) {
        root.send("restore", [String(id)], function (res) {
            root.refresh();
            if (callback)
                callback(res);
        });
    }

    function pin(id, pinned) {
        root.send("pin", [String(id), pinned ? "1" : "0"], function () { root.refresh(); });
    }

    function remove(id) {
        root.send("delete", [String(id)], function () { root.refresh(); });
    }

    function clearUnpinned(all) {
        root.send("clear", all ? ["all"] : [], function () { root.refresh(); });
    }

    function get(id) {
        root.detailEntry = null;
        root.send("get", [String(id)], function () { });
    }

    function copyText(text, callback) {
        root.send("copy", [String(text)], callback);
    }

    function loadFavorites() {
        if (root.favoritesLoaded)
            return;
        root.favoritesLoaded = true;
        root.send("favorites", ["emoji"], function (res) {
            if (!res.ok)
                root.favoritesLoaded = false;
        });
        root.send("favorites", ["kaomoji"], function (res) {
            if (!res.ok)
                root.favoritesLoaded = false;
        });
    }

    function favoriteList(name) {
        return name === "kaomoji" ? root.kaomojiFavorites : root.emojiFavorites;
    }

    function isFavorite(name, value) {
        return (root.favoriteList(name) || []).indexOf(String(value)) >= 0;
    }

    function setFavoriteList(name, values) {
        if (name === "kaomoji")
            root.kaomojiFavorites = values;
        else
            root.emojiFavorites = values;
        root.favoritesChanged(name);
    }

    function toggleFavorite(name, value) {
        value = String(value);
        var values = (root.favoriteList(name) || []).slice();
        var index = values.indexOf(value);
        var favorite = index < 0;
        if (favorite)
            values.push(value);
        else
            values.splice(index, 1);
        // Update immediately; the backend response confirms the same order.
        root.setFavoriteList(name, values);
        root.send("favorite", [name, favorite ? "1" : "0", value], function () { });
    }

    function privacy(seconds) {
        var args = seconds > 0 ? ["pause", String(seconds)] : [];
        root.send("privacy", args, function () { root.refresh(); });
    }

    property QtObject internal: Item {
        id: internal

        property Timer commandTimeout: Timer {
            id: commandTimeout
            interval: 5000
            onTriggered: function () {
                if (root.pending)
                    root.finish("");
            }
        }

        property Process ctl: Process {
            id: ctl
            command: []
            stdout: StdioCollector {
                onStreamFinished: function () { root.finish(text); }
            }
            stderr: StdioCollector { }
        }

        // Long-lived event stream: capture happens in the daemon whether or
        // not the window is open, and the UI stays in sync without polling.
        property Process subscriber: Process {
            id: subscriber
            command: [Theme.clipboardCtl, "subscribe"]
            stdout: SplitParser {
                splitMarker: "\n"
                onRead: function (line) {
                    if (String(line).indexOf('"event":"changed"') >= 0)
                        root.refresh();
                }
            }
            stderr: StdioCollector { }
        }
    }

    Component.onCompleted: {
        internal.subscriber.running = true;
        root.send("status", [], function () { root.refresh(); });
        root.loadFavorites();
    }
}
