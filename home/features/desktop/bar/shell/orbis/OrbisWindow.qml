import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.config

// One fullscreen layer surface per monitor; only the monitor under the cursor
// is active.  The donut is placed at the cursor, clamped so it always fits.
PanelWindow {
    id: win

    property var targetScreen: null
    property var modelData: null
    property real openProgress: 0

    readonly property string screenName: targetScreen ? String(targetScreen.name || "") : ""
    readonly property bool active: OrbisState.open
        && OrbisState.screenName === screenName && screenName.length > 0
    readonly property real screenW: targetScreen ? Number(targetScreen.width) || 1920 : 1920
    readonly property real screenH: targetScreen ? Number(targetScreen.height) || 1080 : 1080
    readonly property real edge: 8
    readonly property real menuX: Math.max(edge, Math.min(
        OrbisState.cursorX - menu.ringSize / 2, screenW - menu.ringSize - edge))
    readonly property real menuY: Math.max(edge, Math.min(
        OrbisState.cursorY - menu.ringSize / 2, screenH - menu.ringSize - edge))

    screen: targetScreen
    visible: win.active
    color: "transparent"
    focusable: true
    aboveWindows: true
    // -1 makes the overlay cover the whole output instead of the area left
    // over after the bar's exclusive zone.  Without it the layer starts below
    // the bar and the donut is drawn/clicked a bar-height away from the cursor.
    exclusiveZone: -1
    surfaceFormat.opaque: false
    anchors.left: true
    anchors.right: true
    anchors.top: true
    anchors.bottom: true

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "orbis-hub"
    WlrLayershell.keyboardFocus: win.active ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    HyprlandFocusGrab {
        active: win.active
        windows: [win]
        onCleared: if (win.active) OrbisState.close()
    }

    onActiveChanged: {
        if (win.active) {
            win.openProgress = 0;
            reveal.restart();
            focusTimer.restart();
        } else {
            win.openProgress = 0;
        }
    }

    NumberAnimation {
        id: reveal
        target: win
        property: "openProgress"
        from: 0
        to: 1
        duration: 180
        easing.type: Easing.OutCubic
    }

    Timer {
        id: focusTimer
        interval: 50
        repeat: false
        onTriggered: keyHandler.forceActiveFocus()
    }

    Item {
        id: keyHandler
        anchors.fill: parent
        focus: win.active
        Keys.onEscapePressed: {
            if (OrbisState.busy) OrbisState.cancel();
            else OrbisState.close();
        }
    }

    MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
        onClicked: function (mouse) {
            win.handleClick(mouse.x, mouse.y, mouse.button);
        }
        onPositionChanged: function (mouse) {
            win.updateHover(mouse.x, mouse.y);
        }
        onWheel: function (wheel) {
            if (wheel.angleDelta.y !== 0) OrbisState.flip();
        }
    }

    DonutMenu {
        id: menu
        x: win.menuX
        y: win.menuY
        openProgress: win.openProgress

        actions: OrbisState.actions
        hoverIndex: OrbisState.hoverIndex
        hoveredItem: OrbisState.hoveredItem
        face: OrbisState.face
        busy: OrbisState.busy
        status: OrbisState.status
        progress: OrbisState.progress
        title: OrbisState.centerTitle
        subtitle: OrbisState.busy || OrbisState.status !== "idle"
            ? (OrbisState.notice || OrbisState.detail)
            : OrbisState.centerSubtitle
        hint: OrbisState.centerHint
    }

    function updateHover(px, py) {
        if (!win.active) return;
        if (OrbisState.busy || OrbisState.status !== "idle") {
            OrbisState.hoverIndex = -1;
            return;
        }
        var hit = menu.hitTest(px - menu.x, py - menu.y);
        OrbisState.hoverIndex = hit.kind === "slice" ? hit.index : -1;
    }

    function handleClick(px, py, button) {
        if (!win.active) return;

        var hit = menu.hitTest(px - menu.x, py - menu.y);

        if (OrbisState.busy || OrbisState.status === "cancelling") {
            // The menu is modal while a task runs: the centre cancels, and
            // clicking away (or Esc) dismisses it and cancels the task too.
            if (hit.kind === "center" || OrbisState.busy) OrbisState.cancel();
            return;
        }
        if (OrbisState.status !== "idle") {
            OrbisState.close();
            return;
        }
        if (button === Qt.RightButton) {
            OrbisState.close();
            return;
        }
        if (hit.kind === "center") {
            if (OrbisState.group) OrbisState.backToRing();
            else OrbisState.close();
            return;
        }
        if (hit.kind === "outside") {
            OrbisState.close();
            return;
        }
        if (hit.kind === "slice") {
            var item = menu.itemAt(hit.index);
            if (!item) return;
            if (item.kind === "group") OrbisState.enterGroup(item);
            else OrbisState.activate(item);
        }
    }
}
