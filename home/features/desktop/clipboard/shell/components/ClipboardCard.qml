import QtQuick
import qs.config
import qs.clipboard.core
import "../core/Format.js" as Format

Rectangle {
    id: root

    property var entry: ({})
    property string query: ""
    property bool selected: false
    property bool copied: false
    property bool actionHover: false
    readonly property bool hovered: cardMouse.containsMouse || actionHover

    signal activate(var id)
    signal pin(var id, bool pinned)
    signal remove(var id)
    signal details(var id)

    width: parent ? parent.width : 0
    height: ClipboardTheme.cardHeight
    radius: ClipboardTheme.cardRadius
    color: selected ? ClipboardTheme.cardHover : ClipboardTheme.card
    border.color: root.entry.pinned
        ? Qt.rgba(ClipboardTheme.secondary.r, ClipboardTheme.secondary.g, ClipboardTheme.secondary.b, 0.45)
        : selected ? Qt.rgba(ClipboardTheme.accent.r, ClipboardTheme.accent.g, ClipboardTheme.accent.b, 0.42) : ClipboardTheme.border
    border.width: 1
    // Text is explicitly line-limited below. Clipping is the final guard so a
    // pathological string can never paint over the next card.
    clip: true

    Behavior on color { ColorAnimation { duration: ClipboardTheme.fast } }
    Behavior on border.color { ColorAnimation { duration: ClipboardTheme.fast } }

    // Quiet visual difference for pinned entries.
    Rectangle {
        visible: !!root.entry.pinned
        anchors.left: parent.left
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        width: 2
        radius: 1
        color: ClipboardTheme.secondary
        opacity: 0.65
    }

    // Body never changes width when actions appear — the right gutter is
    // permanently reserved, so hovering a card cannot reflow its text.
    Item {
        id: body
        anchors.fill: parent
        anchors.leftMargin: 14
        anchors.rightMargin: 132
        anchors.topMargin: 9
        anchors.bottomMargin: 9
        clip: true

        Column {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: 4

            Row {
                spacing: 6

                Rectangle {
                    width: badgeText.implicitWidth + 12
                    height: 16
                    radius: 8
                    color: root.entry.kind === "image"
                        ? Qt.rgba(ClipboardTheme.secondary.r, ClipboardTheme.secondary.g, ClipboardTheme.secondary.b, 0.16)
                        : Qt.rgba(ClipboardTheme.emerald.r, ClipboardTheme.emerald.g, ClipboardTheme.emerald.b, 0.14)
                    Text {
                        id: badgeText
                        text: Format.kindLabel(root.entry.kind)
                        color: root.entry.kind === "image" ? ClipboardTheme.secondary : ClipboardTheme.emerald
                        font.pixelSize: Theme.fontSize - 5
                        font.family: Theme.fontFamily
                        font.letterSpacing: 0.8
                        anchors.centerIn: parent
                    }
                }

                Text {
                    visible: !!root.entry.pinned
                    text: "★"
                    color: ClipboardTheme.secondary
                    font.pixelSize: Theme.fontSize - 2
                    font.family: Theme.fontFamily
                    anchors.verticalCenter: parent.verticalCenter
                }

                Text {
                    visible: !!root.entry.domain
                    text: root.entry.domain
                    color: ClipboardTheme.muted
                    font.pixelSize: Theme.fontSize - 4
                    font.family: Theme.fontFamily
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.max(0, body.width - 150)
                    elide: Text.ElideRight
                }
            }

            Item {
                width: parent.width
                height: 34

                Image {
                    id: thumbnail
                    visible: root.entry.kind === "image" && !!root.entry.thumbPath
                    anchors.left: parent.left
                    anchors.top: parent.top
                    width: 92
                    height: 30
                    fillMode: Image.PreserveAspectFit
                    asynchronous: true
                    cache: true
                    source: root.entry.thumbPath || ""
                }

                Rectangle {
                    id: swatch
                    visible: root.entry.kind === "color"
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    width: 26
                    height: 26
                    radius: 6
                    border.color: ClipboardTheme.border
                    color: {
                        var value = String(root.entry.color || "");
                        if (/^#(?:[0-9a-f]{3}|[0-9a-f]{6}|[0-9a-f]{8})$/i.test(value))
                            return value;
                        return ClipboardTheme.surface;
                    }
                }

                Text {
                    id: previewText
                    visible: root.entry.kind !== "image"
                    anchors.left: root.entry.kind === "color" ? swatch.right : parent.left
                    anchors.leftMargin: root.entry.kind === "color" ? 10 : 0
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    // Plain text is intentional: maximumLineCount/elide are not
                    // honoured for RichText in Qt Quick, which previously made
                    // long highlighted previews overflow into neighbouring cards.
                    text: String(root.entry.preview || "")
                    color: ClipboardTheme.text
                    font.pixelSize: Theme.fontSize - 1
                    font.family: root.entry.kind === "code" || root.entry.kind === "json"
                        ? ClipboardTheme.monoFont : Theme.fontFamily
                    wrapMode: Text.WrapAnywhere
                    maximumLineCount: 2
                    elide: Text.ElideRight
                    lineHeight: 1.05
                    clip: true
                }

                Text {
                    visible: root.entry.kind === "image"
                    anchors.left: thumbnail.right
                    anchors.leftMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.entry.thumbPath ? String(Math.round(root.entry.bytes / 1024)) + " KB preview" : "Image"
                    color: ClipboardTheme.textDim
                    font.pixelSize: Theme.fontSize - 2
                    font.family: Theme.fontFamily
                }
            }
        }
    }

    // Fixed-size action buttons. They are siblings *above* cardMouse, so
    // their own hit areas win without negative margins overlapping each other.
    Column {
        id: actionColumn
        z: 6
        anchors.right: parent.right
        anchors.rightMargin: 12
        anchors.verticalCenter: parent.verticalCenter
        width: 116
        spacing: 4

        Text {
            anchors.right: parent.right
            text: Format.relativeTime(root.entry.createdAt)
            color: ClipboardTheme.muted
            font.pixelSize: Theme.fontSize - 4
            font.family: Theme.fontFamily
        }

        Row {
            id: actionRow
            anchors.right: parent.right
            spacing: 2

            Repeater {
                model: ["pin", "copy", "expand", "delete"]

                delegate: Rectangle {
                    readonly property string action: modelData
                    readonly property bool focused: buttonMouse.containsMouse
                    readonly property bool alwaysVisible: action === "pin" || action === "delete"

                    width: 24
                    height: 24
                    radius: 6
                    color: focused
                        ? Qt.rgba(ClipboardTheme.cardHover.r, ClipboardTheme.cardHover.g, ClipboardTheme.cardHover.b, 0.95)
                        : "transparent"
                    opacity: alwaysVisible ? (action === "delete" ? 0.85 : 1) : (root.hovered ? 1 : 0.55)

                    Behavior on opacity { NumberAnimation { duration: ClipboardTheme.fast } }
                    Behavior on color { ColorAnimation { duration: ClipboardTheme.fast } }

                    Text {
                        anchors.centerIn: parent
                        text: {
                            if (action === "pin") return root.entry.pinned ? "★" : "☆";
                            if (action === "copy") return "▣";
                            if (action === "expand") return "↗";
                            return "×";
                        }
                        color: {
                            if (action === "pin") return focused || root.entry.pinned ? ClipboardTheme.secondary : ClipboardTheme.muted;
                            if (action === "copy") return focused ? ClipboardTheme.accent : ClipboardTheme.muted;
                            if (action === "expand") return focused ? ClipboardTheme.text : ClipboardTheme.muted;
                            return focused ? ClipboardTheme.emerald : ClipboardTheme.muted;
                        }
                        font.pixelSize: action === "delete" ? Theme.fontSize + 2 : Theme.fontSize
                        font.family: Theme.fontFamily
                    }

                    MouseArea {
                        id: buttonMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onEntered: root.actionHover = true
                        onExited: root.actionHover = false
                        onClicked: {
                            mouse.accepted = true;
                            if (action === "pin")
                                root.pin(root.entry.id, !root.entry.pinned);
                            else if (action === "copy")
                                root.activate(root.entry.id);
                            else if (action === "expand")
                                root.details(root.entry.id);
                            else
                                root.remove(root.entry.id);
                        }
                    }
                }
            }
        }
    }

    // Whole-card click target, below the action buttons but above the body.
    MouseArea {
        id: cardMouse
        z: 5
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.activate(root.entry.id)
    }

    // Immediate, quiet feedback while the restore command is in flight.
    Rectangle {
        z: 4
        anchors.fill: parent
        radius: root.radius
        color: ClipboardTheme.accent
        opacity: root.copied ? 0.12 : 0

        Behavior on opacity { NumberAnimation { duration: ClipboardTheme.normal } }
    }
}
