pragma Singleton
import QtQuick

QtObject {
    id: root

    property string activePopup: ""
    property var barWindow: null
    property string osdText: ""
    property bool clockAlt: false
    property int calendarMonth: new Date().getMonth()
    property int calendarYear: new Date().getFullYear()

    function open(id) {
        if (root.activePopup === id) {
            root.close(id);
            return;
        }
        root.activePopup = id;
    }

    function close(id) {
        if (root.activePopup === id)
            root.activePopup = "";
        if (root.barWindow)
            root.barWindow.activePopup = "";
    }
}
