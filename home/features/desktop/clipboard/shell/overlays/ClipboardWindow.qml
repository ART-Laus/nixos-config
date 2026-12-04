import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs.config
import qs.clipboard.core
import qs.clipboard.components

PanelWindow {
    id: win

    property var targetScreen: null
    // Quickshell's Variants injects the model item into the delegate root.
    property var modelData: null
    readonly property string screenName: targetScreen ? String(targetScreen.name || "") : ""
    property bool active: ClipboardState.open && ClipboardState.screenName === screenName && screenName.length > 0
    property real progress: 0
    property var visibleEntries: []
    property var emojiItems: []
    property var kaomojiItems: []
    property string pasteTarget: ""

    readonly property int panelWidth: Math.min(ClipboardTheme.maxWidth,
        Math.floor((targetScreen ? targetScreen.width : 1280) * ClipboardTheme.widthRatio))
    readonly property int panelHeight: Math.min(ClipboardTheme.maxHeight,
        Math.floor((targetScreen ? targetScreen.height : 800) * ClipboardTheme.heightRatio))

    HyprlandFocusGrab {
        id: focusGrab
        active: win.active
        windows: [win]
        onCleared: function () {
            if (win.active)
                ClipboardState.close();
        }
    }

    WlrLayershell.keyboardFocus: win.active ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    screen: targetScreen
    implicitWidth: win.panelWidth
    implicitHeight: win.panelHeight
    visible: win.active || win.progress > 0.01
    color: "transparent"
    focusable: true
    aboveWindows: true
    exclusiveZone: 0
    surfaceFormat.opaque: false
    anchors.left: true
    anchors.top: true
    margins.left: targetScreen ? Math.max(8, Math.floor((targetScreen.width - win.panelWidth) / 2)) : 8
    margins.top: targetScreen ? Math.max(16, Math.floor((targetScreen.height - win.panelHeight) / 2)) : 16

    mask: Region { item: content; radius: ClipboardTheme.radius }
    BackgroundEffect.blurRegion: Region { item: content; radius: ClipboardTheme.radius }

    onActiveChanged: function () {
        if (win.active) {
            win.setProgress(1);
            ClipboardService.refresh();
            win.syncMode();
        } else {
            ClipboardState.detailId = 0;
            ClipboardState.confirmAction = "";
            win.setProgress(0);
        }
    }

    function setProgress(value) {
        revealAnimation.to = value;
        revealAnimation.duration = value === 1 ? ClipboardTheme.normal : ClipboardTheme.fast;
        revealAnimation.restart();
    }

    NumberAnimation {
        id: revealAnimation
        target: win
        property: "progress"
        easing.type: Easing.OutCubic
    }

    Timer {
        id: focusTimer
        interval: 60
        onTriggered: search.forceFocus()
    }

    Timer {
        id: copiedTimer
        interval: 700
        onTriggered: ClipboardState.copiedId = 0
    }

    Timer {
        id: toastTimer
        interval: 1800
        onTriggered: ClipboardState.toast = ""
    }

    // --- restore → focus previous window → paste --------------------------
    Timer {
        id: refocusDelay
        interval: 200
        onTriggered: function () {
            if (!pasteTarget)
                return;
            refocusProc.command = ["hyprctl", "dispatch", "focuswindow", "address:" + pasteTarget];
            refocusProc.exec(refocusProc.command);
        }
    }

    Process {
        id: refocusProc
        command: []
        stdout: StdioCollector {
            onStreamFinished: function () { pasteDelay.restart(); }
        }
        stderr: StdioCollector { }
    }

    Timer {
        id: pasteDelay
        interval: 140
        onTriggered: function () {
            var app = String(ClipboardState.previousApp || "");
            // Terminals normally bind paste to Ctrl+Shift+V, while regular
            // text fields use Ctrl+V. Detect the app we came from.
            var terminal = /(alacritty|kitty|wezterm|ghostty|konsole|xterm|foot|tilix|terminology|gnome-terminal|xfce4-terminal)/.test(app);
            var args = terminal
                ? [Theme.clipboardPasteTool, "-M", "ctrl", "-M", "shift", "v"]
                : [Theme.clipboardPasteTool, "-M", "ctrl", "v"];
            ClipboardState.lastPaste = args.join(" ");
            pasteProc.command = args;
            pasteProc.exec(args);
        }
    }

    Process {
        id: pasteProc
        command: []
        stdout: StdioCollector { }
        stderr: StdioCollector {
            onStreamFinished: function () {
                if (String(text || "").trim().length > 0)
                    console.warn("Verdant Clipboard paste failed:", String(text).trim());
            }
        }
    }

    function refreshClipboard() {
        var query = String(ClipboardState.query || "").trim().toLowerCase();
        var tokens = query.split(/\s+/).filter(function (token) { return token.length > 0; });
        var category = ClipboardState.category;
        var result = [];
        var entries = ClipboardService.entries || [];
        for (var i = 0; i < entries.length; i++) {
            var entry = entries[i];
            if (category === "pinned" && !entry.pinned)
                continue;
            if (category === "text" && ["text", "code", "json", "email", "color", "url"].indexOf(entry.kind) < 0)
                continue;
            if (category === "images" && entry.kind !== "image")
                continue;
            if (category === "links" && entry.kind !== "url")
                continue;
            if (tokens.length > 0) {
                var haystack = [entry.preview, entry.filename, entry.domain, entry.kind, entry.app].join(" ").toLowerCase();
                var matches = true;
                for (var t = 0; t < tokens.length; t++) {
                    if (haystack.indexOf(tokens[t]) < 0) {
                        matches = false;
                        break;
                    }
                }
                if (!matches)
                    continue;
            }
            result.push(entry);
        }
        win.visibleEntries = result;
        view.currentIndex = result.length > 0 ? Math.min(Math.max(view.currentIndex, 0), result.length - 1) : -1;
    }

    function refreshEmoji() {
        ClipboardCatalog.ensureEmoji();
        win.emojiItems = ClipboardCatalog.filtered("emoji", ClipboardState.query, ClipboardState.category, ClipboardService.emojiFavorites);
        emojiGrid.currentIndex = win.emojiItems.length > 0 ? Math.min(Math.max(emojiGrid.currentIndex, 0), win.emojiItems.length - 1) : -1;
    }

    function refreshKaomoji() {
        ClipboardCatalog.ensureKaomoji();
        win.kaomojiItems = ClipboardCatalog.filtered("kaomoji", ClipboardState.query, ClipboardState.category, ClipboardService.kaomojiFavorites);
        kaomojiGrid.currentIndex = win.kaomojiItems.length > 0 ? Math.min(Math.max(kaomojiGrid.currentIndex, 0), win.kaomojiItems.length - 1) : -1;
    }

    function refreshCurrent() {
        if (ClipboardState.mode === "clipboard")
            win.refreshClipboard();
        else if (ClipboardState.mode === "emoji")
            win.refreshEmoji();
        else
            win.refreshKaomoji();
    }

    function resetSelection() {
        if (ClipboardState.mode === "clipboard")
            view.currentIndex = win.visibleEntries.length > 0 ? 0 : -1;
        else if (ClipboardState.mode === "emoji")
            emojiGrid.currentIndex = win.emojiItems.length > 0 ? 0 : -1;
        else
            kaomojiGrid.currentIndex = win.kaomojiItems.length > 0 ? 0 : -1;
    }

    function syncMode() {
        var mode = ClipboardState.mode;
        if (mode !== "clipboard")
            ClipboardState.detailId = 0;
        win.refreshCurrent();
        search.text = ClipboardState.query;
        search.placeholder = win.placeholderFor(mode);
        win.resetSelection();
        focusTimer.restart();
    }

    function placeholderFor(mode) {
        if (mode === "emoji")
            return "Search emoji — name or keyword in English / по-русски…";
        if (mode === "kaomoji")
            return "Search kaomoji — mood, name or keyword…";
        return "Search clipboard — text, links, code…";
    }

    function currentEntry() {
        if (view.currentIndex < 0 || view.currentIndex >= win.visibleEntries.length)
            return null;
        return win.visibleEntries[view.currentIndex];
    }

    function currentEmoji() {
        if (emojiGrid.currentIndex < 0 || emojiGrid.currentIndex >= win.emojiItems.length)
            return null;
        return win.emojiItems[emojiGrid.currentIndex];
    }

    function currentKaomoji() {
        if (kaomojiGrid.currentIndex < 0 || kaomojiGrid.currentIndex >= win.kaomojiItems.length)
            return null;
        return win.kaomojiItems[kaomojiGrid.currentIndex];
    }

    function move(dx, dy) {
        if (ClipboardState.mode === "clipboard") {
            if (dy !== 0)
                win.moveClipboard(dy);
            return;
        }
        if (ClipboardState.mode === "emoji")
            emojiGrid.move(dx, dy);
        else
            kaomojiGrid.move(dx, dy);
    }

    function moveClipboard(delta) {
        if (win.visibleEntries.length === 0)
            return;
        var next = view.currentIndex + delta;
        if (next < 0)
            next = 0;
        if (next >= win.visibleEntries.length)
            next = win.visibleEntries.length - 1;
        view.currentIndex = next;
        view.positionViewAtIndex(next, ListView.Contain);
    }

    function activate(id) {
        if (!id)
            return;
        var target = String(ClipboardState.previousWindow || "");
        ClipboardState.selectedId = id;
        ClipboardState.copiedId = id;
        copiedTimer.restart();
        win.pasteTarget = target;
        ClipboardService.restore(id, function (res) {
            if (!res.ok) {
                console.warn("Verdant Clipboard: restore failed");
                return;
            }
            if (target.length > 0)
                refocusDelay.restart();
        });
        ClipboardState.close();
    }

    function activateText(value) {
        if (!value)
            return;
        var target = String(ClipboardState.previousWindow || "");
        ClipboardState.selectedText = value;
        ClipboardService.copyText(value, function (res) {
            if (!res.ok) {
                console.warn("Verdant Clipboard: copy failed");
                return;
            }
            win.pasteTarget = target;
            if (target.length > 0)
                refocusDelay.restart();
        });
        ClipboardState.close();
    }

    function deleteCurrent() {
        var entry = win.currentEntry();
        if (!entry)
            return;
        ClipboardState.toast = "Removed from history";
        toastTimer.restart();
        ClipboardService.remove(entry.id);
    }

    function togglePinCurrent() {
        var entry = win.currentEntry();
        if (!entry)
            return;
        ClipboardService.pin(entry.id, !entry.pinned);
        ClipboardState.toast = entry.pinned ? "Unpinned" : "Pinned";
        toastTimer.restart();
    }

    function toggleFavoriteCurrent() {
        if (ClipboardState.mode === "clipboard") {
            win.togglePinCurrent();
            return;
        }
        var item = ClipboardState.mode === "emoji" ? win.currentEmoji() : win.currentKaomoji();
        if (!item)
            return;
        var name = ClipboardState.mode;
        var favorite = !ClipboardService.isFavorite(name, item.c);
        ClipboardService.toggleFavorite(name, item.c);
        ClipboardState.toast = favorite ? "Added to favorites" : "Removed from favorites";
        toastTimer.restart();
    }

    function toggleFavorite(name, value) {
        ClipboardService.toggleFavorite(name, value);
        // isFavorite() already reflects the new state after the toggle.
        ClipboardState.toast = ClipboardService.isFavorite(name, value) ? "Added to favorites" : "Removed from favorites";
        toastTimer.restart();
    }

    function openDetails(id) {
        if (!id)
            return;
        ClipboardService.get(id);
    }

    function clearSearch() {
        search.text = "";
        ClipboardState.clearQuery();
        search.forceFocus();
    }

    function cycleMode(delta) {
        var modes = ["clipboard", "emoji", "kaomoji"];
        var index = modes.indexOf(ClipboardState.mode);
        if (index < 0)
            index = 0;
        index = (index + delta + modes.length) % modes.length;
        ClipboardState.setMode(modes[index]);
    }

    function activateCurrent() {
        if (ClipboardState.mode === "clipboard") {
            var entry = win.currentEntry();
            if (entry)
                win.activate(entry.id);
        } else if (ClipboardState.mode === "emoji") {
            var emoji = win.currentEmoji();
            if (emoji)
                win.activateText(emoji.c);
        } else {
            var kaomoji = win.currentKaomoji();
            if (kaomoji)
                win.activateText(kaomoji.c);
        }
    }

    function handleKey(event) {
        if (ClipboardState.confirmAction.length > 0) {
            if (event.key === Qt.Key_Escape) {
                ClipboardState.confirmAction = "";
                event.accepted = true;
            }
            return;
        }
        if (event.key === Qt.Key_Escape) {
            if (ClipboardState.detailId > 0) {
                ClipboardState.detailId = 0;
            } else if (ClipboardState.query.length > 0) {
                win.clearSearch();
            } else {
                ClipboardState.close();
            }
            event.accepted = true;
            return;
        }

        var control = (event.modifiers & Qt.ControlModifier) !== 0;
        var shift = (event.modifiers & Qt.ShiftModifier) !== 0;
        if (control) {
            if (event.key === Qt.Key_1) {
                ClipboardState.setMode("clipboard");
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_2) {
                ClipboardState.setMode("emoji");
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_3) {
                ClipboardState.setMode("kaomoji");
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_F) {
                search.forceFocus();
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_L) {
                win.clearSearch();
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_P) {
                win.toggleFavoriteCurrent();
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_Delete && ClipboardState.mode === "clipboard") {
                if (shift)
                    ClipboardState.confirmAction = "clearUnpinned";
                else
                    win.deleteCurrent();
                event.accepted = true;
                return;
            }
        }

        if (ClipboardState.detailId > 0)
            return;

        if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
            win.cycleMode(event.key === Qt.Key_Backtab || shift ? -1 : 1);
            event.accepted = true;
            return;
        }
        if (event.key === Qt.Key_Up) {
            win.move(0, -1);
            event.accepted = true;
            return;
        }
        if (event.key === Qt.Key_Down) {
            win.move(0, 1);
            event.accepted = true;
            return;
        }
        if ((event.key === Qt.Key_Left || event.key === Qt.Key_Right) && ClipboardState.mode !== "clipboard") {
            win.move(event.key === Qt.Key_Left ? -1 : 1, 0);
            event.accepted = true;
            return;
        }
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            win.activateCurrent();
            event.accepted = true;
            return;
        }
        // Plain Delete removes a history entry only when there is no search
        // text to edit; otherwise it belongs to the focused text field.
        // Ctrl+Delete always removes (handled above).
        if (event.key === Qt.Key_Delete && ClipboardState.mode === "clipboard" && ClipboardState.query.length === 0) {
            win.deleteCurrent();
            event.accepted = true;
        }
    }

    function badgeText() {
        if (ClipboardState.mode === "clipboard")
            return String(ClipboardService.counts.all || 0) + " entries";
        if (ClipboardState.mode === "emoji")
            return ClipboardCatalog.emoji ? String(ClipboardCatalog.emoji.total) + " emoji" : "Emoji";
        return ClipboardCatalog.kaomoji ? String(ClipboardCatalog.kaomoji.total) + " kaomoji" : "Kaomoji";
    }

    function footerHint() {
        if (ClipboardState.mode === "emoji")
            return "↑↓←→ navigate · Enter copy · Ctrl+P favorite · Tab switch";
        if (ClipboardState.mode === "kaomoji")
            return "↑↓←→ navigate · Enter copy · Ctrl+P favorite · Tab switch";
        return "↑↓ navigate · Enter copy · Tab switch · Ctrl+P pin · Ctrl+Del remove";
    }

    function footerCount() {
        if (ClipboardState.mode === "clipboard")
            return String(win.visibleEntries.length) + " shown";
        if (ClipboardState.mode === "emoji")
            return ClipboardCatalog.emojiLoading ? "loading…" : String(win.emojiItems.length) + " results";
        return ClipboardCatalog.kaomojiLoading ? "loading…" : String(win.kaomojiItems.length) + " results";
    }

    Rectangle {
        id: content
        anchors.fill: parent
        radius: ClipboardTheme.radius
        color: ClipboardTheme.surface
        border.color: ClipboardTheme.border
        border.width: 1
        opacity: win.progress
        enabled: win.active && win.progress > 0.3
        scale: 0.985 + 0.015 * win.progress

        transform: Translate { y: (1 - win.progress) * 18 }

        Keys.onPressed: function (event) { win.handleKey(event); }

        Column {
            anchors.fill: parent
            clip: true

            // --- Header -------------------------------------------------
            Item {
                width: parent.width
                height: ClipboardTheme.headerHeight

                Row {
                    anchors.left: parent.left
                    anchors.leftMargin: 18
                    anchors.top: parent.top
                    anchors.topMargin: 12
                    spacing: 10

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Clipboard Center"
                        color: ClipboardTheme.text
                        font.pixelSize: Theme.fontSize + 3
                        font.bold: true
                        font.family: Theme.fontFamily
                    }

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: countText.implicitWidth + 18
                        height: 22
                        radius: 11
                        color: Qt.rgba(ClipboardTheme.emerald.r, ClipboardTheme.emerald.g, ClipboardTheme.emerald.b, 0.16)
                        Text {
                            id: countText
                            anchors.centerIn: parent
                            text: win.badgeText()
                            color: ClipboardTheme.emerald
                            font.pixelSize: Theme.fontSize - 4
                            font.family: Theme.fontFamily
                        }
                    }
                }

                Row {
                    visible: ClipboardState.mode === "clipboard"
                    anchors.right: parent.right
                    anchors.rightMargin: 18
                    anchors.top: parent.top
                    anchors.topMargin: 13
                    spacing: 12

                    Text {
                        property bool hovered: privacyMouse.containsMouse
                        anchors.verticalCenter: parent.verticalCenter
                        text: ClipboardService.pausedFor > 0 ? "◌ Private" : "○ Collecting"
                        color: hovered || ClipboardService.pausedFor > 0 ? ClipboardTheme.secondary : ClipboardTheme.muted
                        font.pixelSize: Theme.fontSize - 3
                        font.family: Theme.fontFamily

                        MouseArea {
                            id: privacyMouse
                            anchors.fill: parent
                            anchors.margins: -5
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                ClipboardService.privacy(ClipboardService.pausedFor > 0 ? 0 : 300);
                                ClipboardState.toast = ClipboardService.pausedFor > 0 ? "Capture resumed" : "Capture paused for 5 min";
                                toastTimer.restart();
                            }
                        }
                    }

                    Text {
                        property bool hovered: clearMouse.containsMouse
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Clear"
                        color: hovered ? ClipboardTheme.accent : ClipboardTheme.muted
                        font.pixelSize: Theme.fontSize - 3
                        font.family: Theme.fontFamily

                        MouseArea {
                            id: clearMouse
                            anchors.fill: parent
                            anchors.margins: -5
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: ClipboardState.confirmAction = "clearUnpinned"
                        }
                    }

                    Text {
                        property bool hovered: deleteAllMouse.containsMouse
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Delete all"
                        color: hovered ? ClipboardTheme.secondary : ClipboardTheme.muted
                        font.pixelSize: Theme.fontSize - 3
                        font.family: Theme.fontFamily

                        MouseArea {
                            id: deleteAllMouse
                            anchors.fill: parent
                            anchors.margins: -5
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: ClipboardState.confirmAction = "clearAll"
                        }
                    }
                }
            }

            // --- Modes --------------------------------------------------
            Item {
                width: parent.width
                height: ClipboardTheme.modeRowHeight

                Row {
                    anchors.left: parent.left
                    anchors.leftMargin: 16
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 7

                    ModeTab {
                        label: "Clipboard"; glyph: "▤"
                        count: ClipboardService.counts.all || 0
                        active: ClipboardState.mode === "clipboard"
                        onClicked: ClipboardState.setMode("clipboard")
                    }
                    ModeTab {
                        label: "Emoji"; glyph: "☺"
                        count: ClipboardService.emojiFavorites.length
                        active: ClipboardState.mode === "emoji"
                        onClicked: ClipboardState.setMode("emoji")
                    }
                    ModeTab {
                        label: "Kaomoji"; glyph: "ツ"
                        count: ClipboardService.kaomojiFavorites.length
                        active: ClipboardState.mode === "kaomoji"
                        onClicked: ClipboardState.setMode("kaomoji")
                    }
                }

                Text {
                    anchors.right: parent.right
                    anchors.rightMargin: 18
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Ctrl+1 · 2 · 3"
                    color: ClipboardTheme.muted
                    font.pixelSize: Theme.fontSize - 5
                    font.family: Theme.fontFamily
                }
            }

            // --- Search -------------------------------------------------
            Item {
                width: parent.width
                height: ClipboardTheme.searchRowHeight

                SearchField {
                    id: search
                    anchors.left: parent.left
                    anchors.leftMargin: 16
                    anchors.right: parent.right
                    anchors.rightMargin: 16
                    anchors.verticalCenter: parent.verticalCenter
                    placeholder: win.placeholderFor(ClipboardState.mode)
                    onKeyEvent: function (event) { win.handleKey(event); }
                    onTextChanged: ClipboardState.setQuery(text)
                    onCleared: win.refreshCurrent()
                }
            }

            // --- Categories ---------------------------------------------
            Item {
                width: parent.width
                height: ClipboardTheme.categoryRowHeight

                Flickable {
                    anchors.fill: parent
                    visible: ClipboardState.mode === "clipboard"
                    contentWidth: clipboardCategories.implicitWidth + 32
                    contentHeight: height
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds

                    Row {
                        id: clipboardCategories
                        x: 16
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 6

                        CategoryTab {
                            label: "All"; glyph: "◇"; count: ClipboardService.counts.all || 0
                            active: ClipboardState.category === "all"
                            activeColor: ClipboardTheme.accent
                            onClicked: ClipboardState.setCategory("all")
                        }
                        CategoryTab {
                            label: "Pinned"; glyph: "★"; count: ClipboardService.counts.pinned || 0
                            active: ClipboardState.category === "pinned"
                            activeColor: ClipboardTheme.secondary
                            onClicked: ClipboardState.setCategory("pinned")
                        }
                        CategoryTab {
                            label: "Text"; glyph: "▤"; count: ClipboardService.counts.text || 0
                            active: ClipboardState.category === "text"
                            onClicked: ClipboardState.setCategory("text")
                        }
                        CategoryTab {
                            label: "Images"; glyph: "▣"; count: ClipboardService.counts.images || 0
                            active: ClipboardState.category === "images"
                            activeColor: ClipboardTheme.secondary
                            onClicked: ClipboardState.setCategory("images")
                        }
                        CategoryTab {
                            label: "Links"; glyph: "↗"; count: ClipboardService.counts.links || 0
                            active: ClipboardState.category === "links"
                            onClicked: ClipboardState.setCategory("links")
                        }
                    }
                }

                Flickable {
                    anchors.fill: parent
                    visible: ClipboardState.mode === "emoji"
                    contentWidth: emojiCategories.implicitWidth + 32
                    contentHeight: height
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds

                    Row {
                        id: emojiCategories
                        x: 16
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 6

                        CategoryTab {
                            label: "All"; glyph: "◇"
                            count: ClipboardCatalog.emoji ? ClipboardCatalog.emoji.total : 0
                            active: ClipboardState.category === "all"
                            onClicked: ClipboardState.setCategory("all")
                        }
                        CategoryTab {
                            label: "Favorites"; glyph: "★"
                            count: ClipboardService.emojiFavorites.length
                            active: ClipboardState.category === "favorites"
                            activeColor: ClipboardTheme.secondary
                            onClicked: ClipboardState.setCategory("favorites")
                        }
                        Repeater {
                            model: ClipboardCatalog.emoji ? ClipboardCatalog.emoji.categories : []
                            delegate: CategoryTab {
                                required property var modelData
                                label: modelData.label
                                count: ClipboardCatalog.emoji ? (ClipboardCatalog.emoji.counts[modelData.id] || 0) : 0
                                active: ClipboardState.category === modelData.id
                                onClicked: ClipboardState.setCategory(modelData.id)
                            }
                        }
                    }
                }

                Flickable {
                    anchors.fill: parent
                    visible: ClipboardState.mode === "kaomoji"
                    contentWidth: kaomojiCategories.implicitWidth + 32
                    contentHeight: height
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds

                    Row {
                        id: kaomojiCategories
                        x: 16
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 6

                        CategoryTab {
                            label: "All"; glyph: "◇"
                            count: ClipboardCatalog.kaomoji ? ClipboardCatalog.kaomoji.total : 0
                            active: ClipboardState.category === "all"
                            onClicked: ClipboardState.setCategory("all")
                        }
                        CategoryTab {
                            label: "Favorites"; glyph: "★"
                            count: ClipboardService.kaomojiFavorites.length
                            active: ClipboardState.category === "favorites"
                            activeColor: ClipboardTheme.secondary
                            onClicked: ClipboardState.setCategory("favorites")
                        }
                        Repeater {
                            model: ClipboardCatalog.kaomoji ? ClipboardCatalog.kaomoji.categories : []
                            delegate: CategoryTab {
                                required property var modelData
                                label: modelData.label
                                count: ClipboardCatalog.kaomoji ? (ClipboardCatalog.kaomoji.counts[modelData.id] || 0) : 0
                                active: ClipboardState.category === modelData.id
                                onClicked: ClipboardState.setCategory(modelData.id)
                            }
                        }
                    }
                }
            }

            // --- Content ------------------------------------------------
            Item {
                width: parent.width
                height: Math.max(0, parent.height
                    - ClipboardTheme.headerHeight
                    - ClipboardTheme.modeRowHeight
                    - ClipboardTheme.searchRowHeight
                    - ClipboardTheme.categoryRowHeight
                    - ClipboardTheme.footerHeight)

                ListView {
                    id: view
                    visible: ClipboardState.mode === "clipboard"
                    anchors.fill: parent
                    model: win.visibleEntries
                    clip: true
                    spacing: 5
                    currentIndex: 0
                    boundsBehavior: Flickable.StopAtBounds
                    section.property: "group"
                    section.criteria: ViewSection.FullString
                    section.delegate: SectionHeader { }
                    delegate: ClipboardCard {
                        entry: modelData
                        query: ClipboardState.query
                        selected: view.currentIndex === index
                        copied: ClipboardState.copiedId === modelData.id
                        onActivate: function (id) { win.activate(id); }
                        onPin: function (id, pinned) { ClipboardService.pin(id, pinned); }
                        onRemove: function (id) { ClipboardService.remove(id); }
                        onDetails: function (id) { win.openDetails(id); }
                    }
                }

                Rectangle {
                    visible: ClipboardState.mode === "clipboard" && view.contentHeight > view.height
                    anchors.right: parent.right
                    anchors.rightMargin: 4
                    width: 3
                    radius: 1.5
                    color: ClipboardTheme.border
                    height: Math.max(24, view.height * view.height / Math.max(1, view.contentHeight))
                    y: view.contentY / Math.max(1, view.contentHeight - view.height) * (view.height - height)
                }

                EmojiGrid {
                    id: emojiGrid
                    visible: ClipboardState.mode === "emoji"
                    anchors.fill: parent
                    items: win.emojiItems
                    favorites: ClipboardService.emojiFavorites
                    emptyText: ClipboardCatalog.emojiLoading
                        ? "Loading emoji…"
                        : ClipboardCatalog.emojiError.length > 0
                            ? ClipboardCatalog.emojiError
                            : ClipboardState.query.length > 0 || ClipboardState.category !== "all"
                                ? "No emoji match this search"
                                : "No emoji available"
                    onActivated: function (item) { win.activateText(item.c); }
                    onFavoriteToggled: function (value, favorite) { win.toggleFavorite("emoji", value); }
                }

                KaomojiGrid {
                    id: kaomojiGrid
                    visible: ClipboardState.mode === "kaomoji"
                    anchors.fill: parent
                    items: win.kaomojiItems
                    favorites: ClipboardService.kaomojiFavorites
                    emptyText: ClipboardCatalog.kaomojiLoading
                        ? "Loading kaomoji…"
                        : ClipboardCatalog.kaomojiError.length > 0
                            ? ClipboardCatalog.kaomojiError
                            : ClipboardState.query.length > 0 || ClipboardState.category !== "all"
                                ? "No kaomoji match this search"
                                : "No kaomoji available"
                    onActivated: function (item) { win.activateText(item.c); }
                    onFavoriteToggled: function (value, favorite) { win.toggleFavorite("kaomoji", value); }
                }

                Text {
                    visible: ClipboardState.mode === "clipboard" && win.visibleEntries.length === 0
                    anchors.centerIn: parent
                    text: ClipboardState.query.length > 0 ? "No matches" : "Nothing here yet"
                    color: ClipboardTheme.muted
                    font.pixelSize: Theme.fontSize
                    font.family: Theme.fontFamily
                }
            }

            // --- Footer -------------------------------------------------
            Item {
                width: parent.width
                height: ClipboardTheme.footerHeight

                Text {
                    anchors.left: parent.left
                    anchors.leftMargin: 18
                    anchors.verticalCenter: parent.verticalCenter
                    text: ClipboardService.pausedFor > 0 && ClipboardState.mode === "clipboard"
                        ? "Privacy pause · " + ClipboardService.pausedFor + "s · existing history kept"
                        : win.footerHint()
                    color: ClipboardTheme.muted
                    font.pixelSize: Theme.fontSize - 5
                    font.family: Theme.fontFamily
                }

                Text {
                    anchors.right: parent.right
                    anchors.rightMargin: 18
                    anchors.verticalCenter: parent.verticalCenter
                    text: win.footerCount()
                    color: ClipboardTheme.muted
                    font.pixelSize: Theme.fontSize - 5
                    font.family: Theme.fontFamily
                }
            }
        }

        Rectangle {
            id: toast
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: ClipboardTheme.footerHeight + 12
            width: toastLabel.implicitWidth + 30
            height: 30
            radius: 15
            color: Qt.rgba(ClipboardTheme.cardHover.r, ClipboardTheme.cardHover.g, ClipboardTheme.cardHover.b, 0.96)
            border.color: ClipboardTheme.border
            opacity: ClipboardState.toast.length > 0 ? 1 : 0
            z: 18

            Behavior on opacity { NumberAnimation { duration: ClipboardTheme.fast } }

            Text {
                id: toastLabel
                anchors.centerIn: parent
                text: ClipboardState.toast
                color: ClipboardTheme.accent
                font.pixelSize: Theme.fontSize - 3
                font.family: Theme.fontFamily
            }
        }

        DetailView {
            visible: ClipboardState.mode === "clipboard" && ClipboardState.detailId > 0 && !!ClipboardService.detailEntry
            entry: ClipboardService.detailEntry
            onBack: ClipboardState.detailId = 0
            onCopy: function (id) { win.activate(id); }
            onKeyEvent: function (event) { win.handleKey(event); }
        }

        ConfirmDialog {
            visible: ClipboardState.confirmAction.length > 0
            title: ClipboardState.confirmAction === "clearAll" ? "Delete everything?" : "Clear history?"
            message: ClipboardState.confirmAction === "clearAll"
                ? "This removes pinned entries and all stored data. This cannot be undone."
                : "Pinned entries are kept. Only the ordinary history will be removed."
            confirmLabel: ClipboardState.confirmAction === "clearAll" ? "Delete all" : "Clear"
            onConfirmed: function () {
                var all = ClipboardState.confirmAction === "clearAll";
                ClipboardService.clearUnpinned(all);
                ClipboardState.confirmAction = "";
                ClipboardState.toast = all ? "All data deleted" : "History cleared";
                toastTimer.restart();
            }
            onCancelled: function () { ClipboardState.confirmAction = ""; }
        }
    }

    Connections {
        target: ClipboardService
        function onListChanged() {
            if (ClipboardState.mode === "clipboard")
                win.refreshClipboard();
        }
        function onEntryReceived(entry) {
            if (entry)
                ClipboardState.detailId = entry.id;
        }
        function onFavoritesChanged(name) {
            if (name === "emoji" && ClipboardState.mode === "emoji")
                win.refreshEmoji();
            else if (name === "kaomoji" && ClipboardState.mode === "kaomoji")
                win.refreshKaomoji();
        }
    }

    Connections {
        target: ClipboardCatalog
        function onEmojiChanged() {
            if (ClipboardState.mode === "emoji")
                win.refreshEmoji();
        }
        function onKaomojiChanged() {
            if (ClipboardState.mode === "kaomoji")
                win.refreshKaomoji();
        }
    }

    Connections {
        target: ClipboardState
        function onModeChanged() { win.syncMode(); }
        function onQueryChanged() {
            win.refreshCurrent();
            if (ClipboardState.mode === "clipboard")
                view.currentIndex = win.visibleEntries.length > 0 ? 0 : -1;
            else if (ClipboardState.mode === "emoji")
                emojiGrid.currentIndex = win.emojiItems.length > 0 ? 0 : -1;
            else
                kaomojiGrid.currentIndex = win.kaomojiItems.length > 0 ? 0 : -1;
        }
        function onCategoryChanged() {
            win.refreshCurrent();
            win.resetSelection();
        }
        function onActivateRequested(id) {
            if (win.active)
                win.activate(id);
        }
    }
}
