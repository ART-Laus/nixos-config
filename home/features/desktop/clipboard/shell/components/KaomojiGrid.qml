import QtQuick
import qs.config
import qs.clipboard.core

Item {
    id: root

    property var items: []
    property var favorites: []
    property string emptyText: "Nothing here yet"
    // Exposed so the shared window can keep the selection in range when the
    // filtered model changes.
    property alias currentIndex: grid.currentIndex

    signal activated(var item)
    signal favoriteToggled(var value, bool favorite)

    function move(dx, dy) {
        if (root.items.length === 0)
            return;
        if (dy < 0)
            grid.moveCurrentIndexUp();
        else if (dy > 0)
            grid.moveCurrentIndexDown();
        else if (dx < 0)
            grid.moveCurrentIndexLeft();
        else if (dx > 0)
            grid.moveCurrentIndexRight();
        grid.positionViewAtIndex(grid.currentIndex, GridView.Contain);
    }

    function resetSelection() {
        grid.currentIndex = root.items.length > 0 ? 0 : -1;
    }

    function faceSize(value) {
        var length = String(value || "").length;
        if (length <= 10) return 20;
        if (length <= 18) return 17;
        if (length <= 28) return 14;
        if (length <= 40) return 12;
        return 10;
    }

    GridView {
        id: grid
        anchors.fill: parent
        anchors.leftMargin: 6
        anchors.rightMargin: 6
        clip: true
        cacheBuffer: 700
        cellWidth: Math.max(1, width / Math.max(2, Math.floor(width / 160)))
        cellHeight: ClipboardTheme.kaomojiCellHeight
        model: root.items
        currentIndex: 0

        delegate: Item {
            id: cell

            required property var modelData
            required property int index
            readonly property var item: modelData
            readonly property bool favorite: (root.favorites || []).indexOf(item.c) >= 0
            readonly property bool selected: grid.currentIndex === index
            readonly property bool hovered: cardMouse.containsMouse || starMouse.containsMouse

            width: grid.cellWidth
            height: grid.cellHeight

            Rectangle {
                id: surface
                anchors.fill: parent
                anchors.margins: 3
                radius: 10
                clip: true
                color: cell.selected
                    ? Qt.rgba(ClipboardTheme.accent.r, ClipboardTheme.accent.g, ClipboardTheme.accent.b, 0.13)
                    : cell.hovered
                        ? Qt.rgba(ClipboardTheme.cardHover.r, ClipboardTheme.cardHover.g, ClipboardTheme.cardHover.b, 0.9)
                        : Qt.rgba(ClipboardTheme.card.r, ClipboardTheme.card.g, ClipboardTheme.card.b, 0.55)
                border.width: 1
                border.color: cell.favorite
                    ? Qt.rgba(ClipboardTheme.secondary.r, ClipboardTheme.secondary.g, ClipboardTheme.secondary.b, 0.45)
                    : cell.selected
                        ? Qt.rgba(ClipboardTheme.accent.r, ClipboardTheme.accent.g, ClipboardTheme.accent.b, 0.45)
                        : ClipboardTheme.border

                Behavior on color { ColorAnimation { duration: ClipboardTheme.fast } }
                Behavior on border.color { ColorAnimation { duration: ClipboardTheme.fast } }

                Column {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    anchors.topMargin: 4
                    anchors.bottomMargin: 4
                    spacing: 2

                    Text {
                        width: parent.width
                        height: 30
                        text: cell.item.c
                        color: ClipboardTheme.text
                        font.family: Theme.fontFamily
                        font.pixelSize: root.faceSize(cell.item.c)
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        elide: Text.ElideRight
                        maximumLineCount: 1
                        clip: true
                    }

                    Text {
                        width: parent.width
                        text: cell.item.n
                        color: ClipboardTheme.muted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize - 6
                        horizontalAlignment: Text.AlignHCenter
                        elide: Text.ElideRight
                        maximumLineCount: 1
                    }
                }

                Text {
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.rightMargin: 3
                    anchors.topMargin: 1
                    visible: cell.favorite || cell.hovered
                    text: cell.favorite ? "★" : "☆"
                    color: cell.favorite ? ClipboardTheme.secondary : ClipboardTheme.muted
                    font.pixelSize: Theme.fontSize - 3
                    font.family: Theme.fontFamily
                }

                MouseArea {
                    id: cardMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.activated(cell.item)
                }

                MouseArea {
                    id: starMouse
                    anchors.right: parent.right
                    anchors.top: parent.top
                    width: 20
                    height: 20
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        mouse.accepted = true;
                        root.favoriteToggled(cell.item.c, !cell.favorite);
                    }
                }
            }
        }
    }

    Text {
        visible: root.items.length === 0
        anchors.centerIn: parent
        width: parent.width - 40
        text: root.emptyText
        color: ClipboardTheme.muted
        font.pixelSize: Theme.fontSize
        font.family: Theme.fontFamily
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
    }
}
