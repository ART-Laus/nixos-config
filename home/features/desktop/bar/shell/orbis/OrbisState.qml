pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import qs.config

QtObject {
    id: root

    // ---- state -----------------------------------------------------------
    property bool open: false
    property string screenName: ""
    property real cursorX: 0
    property real cursorY: 0
    property real screenWidth: 0
    property real screenHeight: 0

    property string profile: ""
    property string title: "Orbis"
    property string summary: ""
    property var front: []
    property var back: []
    property string face: "front"
    property var group: null

    property bool loading: false
    property string error: ""
    property bool busy: false
    property string status: "idle"        // idle | running | cancelling | done | error | cancelled
    property real progress: 0
    property string notice: ""
    property string detail: ""
    property var outputs: []
    property var failures: []
    property int doneCount: 0
    property int totalFiles: 0

    property int hoverIndex: -1
    property string focusAddress: ""
    property bool queryPending: false
    property bool discardQuery: false

    readonly property var actions: group
        ? (Array.isArray(group.children) ? group.children : [])
        : (face === "back" ? back : front)
    readonly property var hoveredItem: hoverIndex >= 0 && hoverIndex < actions.length
        ? actions[hoverIndex] : null
    readonly property string centerTitle: group ? String(group.label || "Ещё") : title
    readonly property string centerSubtitle: group
        ? "Нажмите в центре, чтобы вернуться"
        : (loading ? "Читаю каталог конвертаций…" : summary)
    readonly property string centerHint: {
        if (busy) return status === "cancelling" ? "Отмена…" : "Нажмите в центре, чтобы отменить";
        if (status === "done") return "Готово";
        if (status === "error") return "Ошибка";
        if (status === "cancelled") return "Отменено";
        if (group) return "Назад";
        return (face === "front" && back.length > 0) || (face === "back" && front.length > 0)
            ? "Колесо — другая сторона" : "Клик в центре — закрыть";
    }

    property string backend: Theme.orbisHubBackend
    property string contextPath: Theme.orbisContextPath
    property string downloads: Theme.orbisDownloads
    property string hyprctl: Theme.orbisHyprctl

    signal changed()

    function openOn(name, x, y, w, h) {
        if (runProc.running) {
            runProc.signal(15);
            forceKill.restart();
        }
        // A query for the previous selection may still be running.  Let it
        // finish, throw its answer away, then query the new context.
        if (queryProc.running) {
            discardQuery = true;
            queryPending = true;
        } else {
            discardQuery = false;
            queryPending = false;
        }
        autoClose.stop();
        refocusTimer.stop();
        open = true;
        screenName = String(name || "");
        cursorX = Number(x) || 0;
        cursorY = Number(y) || 0;
        screenWidth = Number(w) || 0;
        screenHeight = Number(h) || 0;
        profile = "";
        title = "Orbis";
        summary = "";
        front = [];
        back = [];
        face = "front";
        group = null;
        loading = true;
        error = "";
        busy = false;
        status = "idle";
        progress = 0;
        notice = "";
        detail = "";
        outputs = [];
        failures = [];
        doneCount = 0;
        totalFiles = 0;
        hoverIndex = -1;
        reload();
        changed();
    }

    function reload() {
        if (!open) return;
        if (queryProc.running) {
            queryPending = true;
            return;
        }
        startQuery();
    }

    function startQuery() {
        if (!open) return;
        loading = true;
        error = "";
        queryProc.command = [root.backend, "query", "--context", root.contextPath];
        queryProc.running = true;
    }

    function applyQuery(text) {
        var data = null;
        try {
            data = JSON.parse(String(text || ""));
        } catch (e) {
            loading = false;
            status = "error";
            error = "Backend вернул некорректный JSON";
            notice = error;
            scheduleClose(6000);
            return;
        }
        if (!data || typeof data !== "object") {
            loading = false;
            status = "error";
            error = "Пустой ответ backend";
            notice = error;
            scheduleClose(6000);
            return;
        }
        if (String(data.error || "").length > 0) {
            loading = false;
            status = "error";
            error = String(data.error);
            notice = error;
            scheduleClose(6000);
            return;
        }
        profile = String(data.profile || "");
        title = String(data.title || "Orbis");
        summary = String(data.summary || "");
        front = Array.isArray(data.front) ? data.front : [];
        back = Array.isArray(data.back) ? data.back : [];
        group = null;
        face = front.length > 0 ? "front" : (back.length > 0 ? "back" : "front");
        hoverIndex = -1;
        var context = data.context && typeof data.context === "object" ? data.context : {};
        totalFiles = Array.isArray(context.files) ? context.files.length : 0;
        focusAddress = context.focus && context.focus.address ? String(context.focus.address) : "";
        loading = false;
        changed();
    }

    function flip() {
        if (busy || loading) return;
        var target = face === "front" ? "back" : "front";
        var list = target === "back" ? back : front;
        if (!Array.isArray(list) || list.length === 0) return;
        face = target;
        group = null;
        hoverIndex = -1;
        changed();
    }

    function enterGroup(item) {
        if (!item || !Array.isArray(item.children) || item.children.length === 0) return;
        group = item;
        hoverIndex = -1;
        changed();
    }

    function backToRing() {
        group = null;
        hoverIndex = -1;
        changed();
    }

    function activate(item) {
        if (!open || busy || !item) return;
        if (item.kind === "group") {
            enterGroup(item);
            return;
        }
        busy = true;
        status = "running";
        progress = 0;
        notice = String(item.label || item.id || "Задача");
        detail = "";
        outputs = [];
        failures = [];
        doneCount = 0;
        autoClose.stop();
        forceKill.stop();
        if (item.kind === "download") {
            runProc.command = [root.backend, "download", "--context", root.contextPath,
                "--dir", root.downloads];
        } else {
            runProc.command = [root.backend, "run", "--context", root.contextPath,
                "--preset", String(item.id || "")];
        }
        runProc.running = true;
        changed();
    }

    function cancel() {
        if (!busy) return;
        status = "cancelling";
        notice = "Отмена…";
        if (runProc.running) {
            runProc.signal(15);
            forceKill.restart();
        }
        scheduleClose(1800);
        changed();
    }

    function close() {
        if (!open) return;
        if (runProc.running) {
            runProc.signal(15);
            forceKill.restart();
        }
        autoClose.stop();
        open = false;
        screenName = "";
        group = null;
        busy = false;
        status = "idle";
        hoverIndex = -1;
        changed();
        refocusTimer.restart();
    }

    function scheduleClose(ms) {
        autoClose.interval = ms;
        autoClose.restart();
    }

    function handleLine(line) {
        if (!line || line.length === 0) return;
        var event = null;
        try {
            event = JSON.parse(line);
        } catch (e) {
            return;
        }
        if (!event || typeof event !== "object") return;
        var kind = String(event.event || "");

        if (kind === "progress") {
            var fraction = Number(event.fraction);
            if (isFinite(fraction)) {
                fraction = Math.max(0, Math.min(1, fraction));
                var total = Math.max(totalFiles, 1);
                progress = Math.max(0, Math.min(1, (doneCount + fraction) / total));
            }
        } else if (kind === "file") {
            if (Array.isArray(event.outputs)) outputs = outputs.concat(event.outputs);
            if (String(event.state || "") === "failed") {
                failures = failures.concat([String(event.source || "") + ": " + String(event.error || "ошибка")]);
            }
            if (String(event.state || "") === "done") doneCount += 1;
            progress = Math.max(progress, Math.min(1, doneCount / Math.max(totalFiles, 1)));
        } else if (kind === "start") {
            status = "running";
        } else if (kind === "url") {
            notice = "Скачиваю видео";
        } else if (kind === "output") {
            var text = String(event.line || "");
            if (text.length > 0) detail = text.length > 120 ? text.slice(0, 117) + "…" : text;
        } else if (kind === "done") {
            if (Array.isArray(event.outputs)) outputs = event.outputs;
            busy = false;
            status = "done";
            progress = 1;
            var converted = Number(event.converted);
            if (isFinite(converted) && converted > 0) {
                notice = "Готово: " + converted + (converted === 1 ? " файл" : " файлов");
            } else if (outputs.length > 0) {
                notice = "Сохранено: " + String(outputs[outputs.length - 1]).split("/").pop();
            } else {
                notice = "Готово";
            }
            scheduleClose(failures.length > 0 ? 8000 : 3000);
        } else if (kind === "cancelled") {
            busy = false;
            status = "cancelled";
            notice = "Отменено";
            scheduleClose(1400);
        } else if (kind === "error") {
            busy = false;
            status = "error";
            notice = String(event.message || "Ошибка");
            error = notice;
            scheduleClose(7000);
        }
        changed();
    }

    function finishRun(code, stderrText) {
        // A done/error/cancelled event already scheduled its own close.
        forceKill.stop();
        if (status === "running" || status === "cancelling") {
            busy = false;
            status = code === 0 ? "done" : "error";
            if (status === "error") {
                var text = String(stderrText || "").trim();
                var tail = text.length > 0 ? text.split("\n").slice(-2).join(" · ") : "";
                notice = tail.length > 0 ? tail : "Код выхода " + String(code);
                error = notice;
                scheduleClose(7000);
            } else {
                notice = "Готово";
                scheduleClose(3000);
            }
            changed();
        }
    }

    // ---- processes -------------------------------------------------------
    property Process queryProc: Process {
        id: queryProc
        stdout: StdioCollector { id: queryOut }
        stderr: StdioCollector { id: queryErr }
        onExited: function (code, status) {
            if (root.discardQuery) {
                // The selection changed while this query was running.
                root.discardQuery = false;
            } else if (root.queryPending) {
                // Same: the answer belongs to the previous context.
            } else if (!root.open) {
                root.loading = false;
                return;
            } else if (code !== 0) {
                root.loading = false;
                root.status = "error";
                root.error = String(queryErr.text || "").trim() || "Backend завершился с ошибкой";
                root.notice = root.error;
                root.scheduleClose(6000);
            } else {
                root.applyQuery(queryOut.text);
            }
            if (root.queryPending) {
                root.queryPending = false;
                root.startQuery();
            }
        }
    }

    property Process runProc: Process {
        id: runProc
        stdout: SplitParser {
            onRead: function (line) { root.handleLine(line); }
        }
        stderr: StdioCollector { id: runErr }
        onExited: function (code, status) {
            root.finishRun(code, runErr.text);
        }
    }

    property Process refocusProc: Process {
        id: refocusProc
        stdout: StdioCollector {}
        stderr: StdioCollector {}
    }

    property Timer refocusTimer: Timer {
        id: refocusTimer
        interval: 90
        repeat: false
        onTriggered: {
            if (root.focusAddress.length === 0) return;
            refocusProc.command = [root.hyprctl, "dispatch", "focuswindow",
                "address:" + root.focusAddress];
            refocusProc.running = true;
        }
    }

    // If a cancelled backend ignores SIGTERM, take it down for real so a new
    // donut cannot inherit a half-dead conversion.
    property Timer forceKill: Timer {
        id: forceKill
        interval: 2500
        repeat: false
        onTriggered: {
            if (runProc.running) runProc.signal(9);
        }
    }

    property Timer autoClose: Timer {
        id: autoClose
        interval: 3000
        repeat: false
        onTriggered: root.close()
    }
}
