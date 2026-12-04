pragma Singleton
import QtQuick

QtObject {
    id: root

    property bool open: false
    property string screenName: ""

    // One shared shell, three independent modes. Each mode keeps its own
    // search text and category so switching back restores that context.
    property string mode: "clipboard"
    property var queries: ({ clipboard: "", emoji: "", kaomoji: "" })
    property var categories: ({ clipboard: "all", emoji: "all", kaomoji: "all" })
    readonly property string query: root.queries[root.mode] || ""
    readonly property string category: root.categories[root.mode] || "all"

    property int copiedId: 0
    property int detailId: 0
    property string confirmAction: ""
    property string toast: ""
    property int selectedId: 0
    property string selectedText: ""
    // Hyprland address of the window that had focus before the panel opened.
    // Used to return focus and paste the restored selection back into it.
    property string previousWindow: ""
    property string previousApp: ""
    property string lastPaste: ""

    signal opened()
    signal closed()
    signal activateRequested(var id)

    function openOn(screen) {
        root.screenName = screen;
        root.open = true;
        root.opened();
    }

    function close() {
        if (!root.open)
            return;
        root.open = false;
        root.detailId = 0;
        root.confirmAction = "";
        root.closed();
    }

    function setMode(value) {
        if (value !== "clipboard" && value !== "emoji" && value !== "kaomoji")
            return;
        if (root.mode === value)
            return;
        root.mode = value;
    }

    function setQuery(value) {
        value = String(value == null ? "" : value);
        if (String(root.queries[root.mode] || "") === value)
            return;
        var next = Object.assign({}, root.queries);
        next[root.mode] = value;
        root.queries = next;
    }

    function setCategory(value) {
        value = String(value == null ? "all" : value);
        if (String(root.categories[root.mode] || "all") === value)
            return;
        var next = Object.assign({}, root.categories);
        next[root.mode] = value;
        root.categories = next;
    }

    function clearQuery() {
        root.setQuery("");
    }

    function notify(message) {
        root.toast = message;
    }
}
