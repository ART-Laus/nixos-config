pragma Singleton
import QtQuick

QtObject {
    id: root

    property bool open: false
    property string screenName: ""
    property string query: ""
    property string category: "all"
    property int copiedId: 0
    property int detailId: 0
    property string confirmAction: ""
    property string toast: ""
    property int selectedId: 0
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

    function setCategory(value) {
        root.category = value;
    }

    function clearQuery() {
        root.query = "";
    }

    function notify(message) {
        root.toast = message;
    }
}
