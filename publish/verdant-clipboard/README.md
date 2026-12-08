# Verdant Clipboard

A persistent Wayland clipboard manager: a stdlib-only Python daemon, a small
CLI client, and a Quickshell UI with text, links, images, pinned entries,
emoji and kaomoji catalogs.

This repository is a standalone mirror of the clipboard component from
`ART-Laus/nixos-config`. The daemon, tests and QML sources are identical;
`shell.qml` and `config/` are a demo host.

## Features

- Watches `wl-paste --watch` and stores text, links and images in SQLite under
  `$XDG_DATA_HOME/verdant-clipboard`.
- Pin, delete, search and filter entries; restores the previous selection on
  start.
- Pastes back into the previously focused window through `wtype`.
- Emoji and kaomoji pickers with curated Unicode catalogs.
- Pause capture temporarily, ignore configured applications and patterns.
- No third-party Python packages: the daemon uses the standard library only.

## Requirements

- Hyprland (the panel uses `HyprlandFocusGrab` and `hyprctl`).
- `wl-clipboard` (`wl-copy`, `wl-paste`), `wtype`, ImageMagick (`magick`).
- Quickshell.
- `JetBrainsMono Nerd Font` for icons and a color emoji font for the picker.

## Run

Start the daemon first, then the UI:

```sh
nix run github:ART-Laus/verdant-clipboard#clipboard-daemon
nix run github:ART-Laus/verdant-clipboard
```

From a clone:

```sh
git clone https://github.com/ART-Laus/verdant-clipboard
cd verdant-clipboard
./scripts/verdant-clipboard daemon &
export VERDANT_CLIPBOARD_CTL="$PWD/scripts/verdant-clipboard-ctl"
quickshell -p .
```

Reveal the panel with the `clipboard` IPC target:

```sh
# from the checkout
qs ipc -p . call clipboard toggle

# if the checkout is installed as ~/.config/quickshell/verdant-clipboard
qs ipc -c verdant-clipboard call clipboard toggle
```

## Configuration

The daemon reads `$XDG_CONFIG_HOME/verdant-clipboard/config.json` when present.
Settings include `maxEntries`, `maxTextBytes`, `maxImageBytes`, `maxOtherBytes`,
`captureImages`, `persistRestore`, `ignoreApps` and `ignorePatterns`.

The UI reads paths from the environment via `config/Theme.qml`:

| Variable | Default | Purpose |
|---|---|---|
| `XDG_DATA_HOME` | `~/.local/share` | SQLite database and thumbnails |
| `VERDANT_CLIPBOARD_CTL` | `verdant-clipboard-ctl` | CLI client binary |
| `VERDANT_PASTE_TOOL` | `wtype` | Tool used to paste into the previous window |
| `VERDANT_CLIPBOARD_CATALOG_DIR` | `$PWD/clipboard/catalogs` | Emoji/kaomoji catalogs |

Backend overrides: `VERDANT_WL_COPY`, `VERDANT_WL_PASTE`, `VERDANT_MAGICK`,
`VERDANT_STATE_DIR`.

### systemd user service

```ini
# ~/.config/systemd/user/verdant-clipboard.service
[Unit]
Description=Verdant Clipboard daemon
PartOf=graphical-session.target

[Service]
ExecStart=%h/.nix-profile/bin/verdant-clipboard
Restart=on-failure

[Install]
WantedBy=graphical-session.target
```

The flake also exports `homeManagerModules.default` for Nix users.

## Tests

```sh
python3 -m unittest discover -s tests -v
```

## Layout

```text
clipboard/     QML component sources (mirrored from clipboard/shell)
backend/       Python daemon and CLI (mirrored from clipboard/backend)
tests/         backend unit tests
scripts/       non-Nix wrappers for the daemon and CLI
config/        Theme, Settings and UIState singletons for the demo host
shell.qml      demo host
```

## License

MIT. See [LICENSE](LICENSE). Unicode catalog data is used under the Unicode
License v3; see `clipboard/catalogs/README.md`.
