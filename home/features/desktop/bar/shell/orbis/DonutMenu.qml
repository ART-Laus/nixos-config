import QtQuick
import qs.config

// The ring itself.  Geometry follows Filee: radius 150, a 42 % hole, equal
// slices, a 3 px gap and a 7 px pop-out under the pointer.  Everything is
// drawn in one Canvas, with crisp QML text on top.
Item {
    id: root

    property var actions: []
    property int hoverIndex: -1
    property string face: "front"
    property bool busy: false
    property string status: "idle"
    property real progress: 0
    property string title: ""
    property string subtitle: ""
    property string hint: ""
    property var hoveredItem: null
    property real openProgress: 1

    readonly property real outerRadius: 150
    readonly property real innerRadius: outerRadius * 0.42
    readonly property real midRadius: (outerRadius + innerRadius) / 2
    readonly property int ringSize: Math.ceil(2 * (outerRadius + 22))
    readonly property real cx: width / 2
    readonly property real cy: height / 2
    readonly property int count: actions ? actions.length : 0
    readonly property real span: count > 0 ? 2 * Math.PI / count : 2 * Math.PI

    readonly property real labelWidth: Math.max(50, Math.min(84,
        2 * Math.PI * midRadius / Math.max(count, 1) - 10))
    readonly property real labelHeight: count > 7 ? 32 : 36

    implicitWidth: ringSize
    implicitHeight: ringSize

    signal activated(var item)
    signal centerClicked()
    signal flipRequested()

    function midAngle(index) {
        return index * root.span;
    }

    function itemAt(index) {
        if (index < 0 || index >= root.count) return null;
        return root.actions[index];
    }

    function hitTest(px, py) {
        var dx = px - root.cx;
        var dy = py - root.cy;
        var distance = Math.sqrt(dx * dx + dy * dy);
        if (distance < root.innerRadius)
            return { kind: "center" };
        if (distance > root.outerRadius + 9 || root.count === 0)
            return { kind: "outside" };
        var angle = Math.atan2(dx, -dy);
        if (angle < 0) angle += 2 * Math.PI;
        var index = Math.floor((angle + root.span / 2) / root.span) % root.count;
        return { kind: "slice", index: index };
    }

    function rgba(color, alpha) {
        return "rgba(" + Math.round(color.r * 255) + "," + Math.round(color.g * 255)
            + "," + Math.round(color.b * 255) + "," + alpha + ")";
    }

    function sliceFill(index) {
        if (root.busy || root.status !== "idle")
            return index === root.hoverIndex ? rgba(Theme.primary, 0.28) : rgba(Theme.panelAlt, 0.48);
        if (index === root.hoverIndex)
            return rgba(Theme.primary, 0.90);
        return rgba(Theme.panelAlt, 0.94);
    }

    function sliceStroke(index) {
        return index === root.hoverIndex
            ? rgba(Theme.primary, 0.96)
            : rgba(Theme.border, 0.82);
    }

    function drawWedge(ctx, x, y, r1, r2, mid, span, fill, stroke) {
        var gap = 3;
        var halfOuter = Math.max(0.001, span / 2 - gap / 2 / r2);
        var halfInner = Math.max(0.001, span / 2 - gap / 2 / r1);
        var base = -Math.PI / 2;
        ctx.beginPath();
        ctx.arc(x, y, r2, base + mid - halfOuter, base + mid + halfOuter, false);
        ctx.arc(x, y, r1, base + mid + halfInner, base + mid - halfInner, true);
        ctx.closePath();
        ctx.fillStyle = fill;
        ctx.fill();
        if (stroke) {
            ctx.strokeStyle = stroke;
            ctx.lineWidth = 1;
            ctx.stroke();
        }
    }

    function paint(ctx) {
        ctx.clearRect(0, 0, width, height);
        if (openProgress <= 0.001) return;

        ctx.save();
        ctx.globalAlpha = Math.min(1, openProgress);
        var scale = 0.82 + 0.18 * Math.min(1, openProgress);
        ctx.translate(cx, cy);
        ctx.scale(scale, scale);
        ctx.translate(-cx, -cy);

        // The ring.
        for (var i = 0; i < count; i++) {
            var mid = midAngle(i);
            var pop = i === hoverIndex ? 7 : 0;
            var ox = Math.sin(mid) * pop;
            var oy = -Math.cos(mid) * pop;
            drawWedge(ctx, cx + ox, cy + oy, innerRadius, outerRadius,
                mid, span, sliceFill(i), sliceStroke(i));
        }

        // The hole: cancels or closes when it is not a group's back button.
        ctx.beginPath();
        ctx.arc(cx, cy, Math.max(6, innerRadius - 3), 0, 2 * Math.PI);
        ctx.fillStyle = rgba(Theme.panel, 0.98);
        ctx.fill();
        ctx.strokeStyle = rgba(Theme.border, 0.9);
        ctx.lineWidth = 1;
        ctx.stroke();

        // Progress ring: replaces Filee's "donut turns into a dial" moment.
        if (busy || status === "done" || status === "error" || status === "cancelled") {
            var radius = outerRadius + 11;
            ctx.beginPath();
            ctx.arc(cx, cy, radius, 0, 2 * Math.PI);
            ctx.strokeStyle = rgba(Theme.border, 0.45);
            ctx.lineWidth = 5;
            ctx.stroke();

            var arcColor = status === "error" ? Theme.error
                : status === "done" ? Theme.primary
                : Theme.secondary;
            ctx.beginPath();
            ctx.arc(cx, cy, radius, -Math.PI / 2,
                -Math.PI / 2 + 2 * Math.PI * Math.max(0, Math.min(1, progress)), false);
            ctx.strokeStyle = rgba(arcColor, 0.95);
            ctx.lineWidth = 5;
            ctx.lineCap = "round";
            ctx.stroke();
        }

        ctx.restore();
    }

    onHoverIndexChanged: canvas.requestPaint()
    onFaceChanged: canvas.requestPaint()
    onBusyChanged: canvas.requestPaint()
    onStatusChanged: canvas.requestPaint()
    onProgressChanged: canvas.requestPaint()
    onOpenProgressChanged: canvas.requestPaint()
    onCountChanged: canvas.requestPaint()
    onActionsChanged: canvas.requestPaint()

    Canvas {
        id: canvas
        anchors.fill: parent
        renderStrategy: Canvas.Cooperative
        onPaint: root.paint(canvas.getContext("2d"))
        Component.onCompleted: requestPaint()
    }

    Repeater {
        model: root.actions

        delegate: Item {
            id: label
            required property var modelData
            required property int index

            readonly property real mid: root.midAngle(index)
            readonly property real pop: index === root.hoverIndex ? 7 : 0
            readonly property bool hot: index === root.hoverIndex
            readonly property bool downloadable: modelData && modelData.kind === "download"
            readonly property bool isGroup: modelData && modelData.kind === "group"

            width: root.labelWidth
            height: root.labelHeight
            x: root.cx + Math.sin(mid) * root.midRadius - width / 2 + Math.sin(mid) * pop
            y: root.cy - Math.cos(mid) * root.midRadius - height / 2 - Math.cos(mid) * pop
            z: 3
            opacity: root.busy ? 0.32 : 1

            Column {
                anchors.centerIn: parent
                width: parent.width
                spacing: 0

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    elide: Text.ElideRight
                    maximumLineCount: 1
                    color: label.hot && !root.busy ? Theme.inverse : Theme.text
                    font.family: Theme.fontFamily
                    font.pixelSize: root.count > 7 ? 10 : 11
                    font.bold: true
                    text: label.modelData ? String(label.modelData.label || "") : ""
                }

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    elide: Text.ElideRight
                    maximumLineCount: 1
                    visible: text.length > 0
                    color: label.hot && !root.busy
                        ? root.rgba(Theme.inverse, 0.72)
                        : (label.downloadable ? Theme.primary : Theme.muted)
                    font.family: Theme.fontFamily
                    font.pixelSize: 8
                    text: {
                        if (!label.modelData) return "";
                        if (label.modelData.caption) return String(label.modelData.caption);
                        if (label.isGroup) return "Ещё";
                        return "";
                    }
                }
            }
        }
    }

    // The hole's content.
    Rectangle {
        id: center
        x: root.cx - root.innerRadius + 4
        y: root.cy - root.innerRadius + 4
        width: Math.max(24, root.innerRadius * 2 - 8)
        height: width
        radius: width / 2
        color: root.rgba(Theme.panel, 0.98)
        border.width: 1
        border.color: root.busy ? root.rgba(Theme.secondary, 0.7) : root.rgba(Theme.border, 0.9)
        z: 4
        opacity: Math.min(1, root.openProgress)

        Column {
            anchors.centerIn: parent
            width: parent.width - 16
            spacing: 2

            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                maximumLineCount: 1
                color: root.busy
                    ? root.rgba(Theme.secondary, 0.95)
                    : root.rgba(Theme.primary, 0.95)
                font.family: Theme.fontFamily
                font.pixelSize: 8
                font.letterSpacing: 0.7
                text: root.busy ? String(root.status === "cancelling" ? "ОТМЕНА" : "ORBIS") : String(root.title || "")
            }

            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
                color: Theme.text
                font.family: Theme.fontFamily
                font.pixelSize: root.busy ? 18 : (root.hoveredItem ? 11 : 12)
                font.bold: true
                text: {
                    if (root.busy) return Math.round(root.progress * 100) + "%";
                    if (root.hoveredItem) return String(root.hoveredItem.label || "");
                    return String(root.title || "Orbis");
                }
            }

            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
                color: root.busy ? Theme.text : root.rgba(Theme.muted, 0.95)
                font.family: Theme.fontFamily
                font.pixelSize: 8
                text: {
                    if (root.busy) return String(root.subtitle || "");
                    if (root.hoveredItem) {
                        var item = root.hoveredItem;
                        if (item.kind === "group") return "Открыть группу";
                        if (item.kind === "download") return "yt-dlp · ~/Downloads";
                        return String(item.caption || item.target || "");
                    }
                    return String(root.subtitle || "");
                }
            }

            Text {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
                color: root.status === "error" ? Theme.error
                    : root.status === "done" ? Theme.primary
                    : root.rgba(Theme.muted, 0.75)
                font.family: Theme.fontFamily
                font.pixelSize: 7
                text: String(root.hint || "")
            }
        }
    }
}
