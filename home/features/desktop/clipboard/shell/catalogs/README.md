# Clipboard Center catalogs

- `emoji.json` is generated from the Unicode emoji test data and CLDR
  annotations (English and Russian). The emoji data is © Unicode, Inc. and is
  used under the Unicode License v3 (https://www.unicode.org/license.txt).
- `kaomoji.json` is a curated set of text emoticons with English and Russian
  search names/keywords.

Both files are plain UTF-8 JSON and are read lazily by
`core/ClipboardCatalog.qml` the first time the corresponding mode is opened.
They are never written to at runtime; user favorites are stored separately in
the existing SQLite settings table.
