pragma Singleton
import QtQuick
import Quickshell.Io
import qs.config

// Lazily loads the static Emoji and Kaomoji catalogs and caches the prepared
// search index for the lifetime of the shell. Catalogs are read from the Nix
// store with `cat`, so the UI thread never parses them more than once.
QtObject {
    id: root

    property var emoji: null
    property var kaomoji: null
    property bool emojiLoading: false
    property bool kaomojiLoading: false
    property string emojiError: ""
    property string kaomojiError: ""

    function ensureEmoji() {
        if (root.emoji || root.emojiLoading)
            return;
        root.emojiLoading = true;
        root.emojiError = "";
        emojiFile.path = Theme.clipboardCatalogDir + "/emoji.json";
    }

    function ensureKaomoji() {
        if (root.kaomoji || root.kaomojiLoading)
            return;
        root.kaomojiLoading = true;
        root.kaomojiError = "";
        kaomojiFile.path = Theme.clipboardCatalogDir + "/kaomoji.json";
    }

    function failEmoji(message) {
        root.emojiLoading = false;
        root.emojiError = message;
    }

    function failKaomoji(message) {
        root.kaomojiLoading = false;
        root.kaomojiError = message;
    }

    function finishEmoji(text) {
        root.emojiLoading = false;
        try {
            var parsed = JSON.parse(String(text || ""));
            root.emoji = root.prepare(parsed);
            root.emojiError = "";
        } catch (e) {
            root.emojiError = "Could not load emoji catalog";
            console.warn("Verdant Clipboard: emoji catalog failed:", e);
        }
    }

    function finishKaomoji(text) {
        root.kaomojiLoading = false;
        try {
            var parsed = JSON.parse(String(text || ""));
            root.kaomoji = root.prepare(parsed);
            root.kaomojiError = "";
        } catch (e) {
            root.kaomojiError = "Could not load kaomoji catalog";
            console.warn("Verdant Clipboard: kaomoji catalog failed:", e);
        }
    }

    function prepare(parsed) {
        var items = Array.isArray(parsed && parsed.items) ? parsed.items : [];
        var categories = Array.isArray(parsed && parsed.categories) ? parsed.categories : [];
        var labels = {};
        for (var c = 0; c < categories.length; c++) {
            var category = categories[c];
            labels[String(category.id)] = String(category.label || "") + " " + String(category.ru || "");
        }
        for (var i = 0; i < items.length; i++) {
            var item = items[i];
            item.c = String(item.c || "");
            item.n = String(item.n || "");
            item.r = String(item.r || "");
            item.k = String(item.k || "");
            item.g = String(item.g || "");
            item.hay = (item.n + " " + item.r + " " + item.k + " " + (labels[item.g] || "") + " " + String(item.s || "")).toLowerCase();
        }
        var counts = {};
        for (var n = 0; n < items.length; n++) {
            var key = items[n].g;
            counts[key] = (counts[key] || 0) + 1;
        }
        return { items: items, categories: categories, counts: counts, total: items.length };
    }

    function dataFor(name) {
        return name === "kaomoji" ? root.kaomoji : root.emoji;
    }

    function filtered(name, query, category, favorites) {
        var data = root.dataFor(name);
        if (!data || !Array.isArray(data.items))
            return [];
        var tokens = String(query || "").trim().toLowerCase().split(/\s+/).filter(function (token) { return token.length > 0; });
        var favoriteList = Array.isArray(favorites) ? favorites : [];
        var favoriteOrder = {};
        for (var f = 0; f < favoriteList.length; f++)
            favoriteOrder[String(favoriteList[f])] = f;

        var matched = {};
        var result = [];
        for (var i = 0; i < data.items.length; i++) {
            var item = data.items[i];
            var isFavorite = item.c in favoriteOrder;
            if (category === "favorites") {
                if (!isFavorite)
                    continue;
            } else if (category && category !== "all" && item.g !== category) {
                continue;
            }
            var matches = true;
            for (var t = 0; t < tokens.length; t++) {
                if (item.hay.indexOf(tokens[t]) < 0) {
                    matches = false;
                    break;
                }
            }
            if (!matches)
                continue;
            if (category === "favorites")
                matched[item.c] = item;
            else
                result.push(item);
        }

        if (category !== "favorites")
            return result;

        // Favorites keep the order in which they were added.
        var ordered = favoriteList.slice().sort(function (a, b) {
            return (favoriteOrder[String(a)] || 0) - (favoriteOrder[String(b)] || 0);
        });
        for (var o = 0; o < ordered.length; o++) {
            var value = String(ordered[o]);
            if (matched[value])
                result.push(matched[value]);
        }
        return result;
    }

    property QtObject internal: Item {
        property FileView emojiFile: FileView {
            id: emojiFile
            path: ""
            watchChanges: false
            printErrors: false
            onLoaded: function () { root.finishEmoji(emojiFile.text()); }
            onLoadFailed: function () { root.failEmoji("Could not load emoji catalog"); }
        }

        property FileView kaomojiFile: FileView {
            id: kaomojiFile
            path: ""
            watchChanges: false
            printErrors: false
            onLoaded: function () { root.finishKaomoji(kaomojiFile.text()); }
            onLoadFailed: function () { root.failKaomoji("Could not load kaomoji catalog"); }
        }
    }
}
