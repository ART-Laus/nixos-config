# Orbis

A radial file-action menu (the "donut") for Wayland desktops. Orbis shows the
actions that make sense for the files or URL you selected: convert, compress,
rotate, trim, remove metadata, download with yt-dlp, and more.

The conversion catalogue and engine are the upstream
[Filee](https://github.com/KnifeLemon/Filee) CLI (MIT), packaged unchanged.
Orbis adds its own Quickshell UI, radial interaction model, Thunar integration
and download action.

This repository is a standalone mirror of the Orbis component from
`ART-Laus/nixos-config`: `orbis/` is the QML menu, `hub/` is the Python bridge
to Filee, and `shell.qml` + `config/` form a demo host.

## Features

- Per-file action ring built from Filee's own conversion catalogue.
- Front/back faces, groups, keyboard focus, cancellable jobs and progress.
- Download action (`yt-dlp`) for URLs.
- Thunar custom action / global hotkey context collection.
- Streaming JSON events from the backend; the UI never shells out directly.

## Requirements

- A Wayland compositor with Hyprland (`hyprctl` is used for cursor position
  and focus restore).
- Quickshell.
- Filee CLI 2.5.0 (the flake fetches and patches it).
- `yt-dlp`, `ffmpeg`, ImageMagick, LibreOffice, Pandoc, Calibre, Tesseract,
  Poppler, 7-Zip and friends for the corresponding formats. The flake bundles
  the full set used by the author.

## Run

```sh
nix run github:ART-Laus/orbis-hub
```

The demo host shows a small **Orbis** pill at the top of the screen. Click it
to collect the current selection (files copied in Thunar, a URL on the
clipboard, or a fresh Thunar selection) and open the donut under the cursor.

From a clone, with the backend on `PATH`:

```sh
git clone https://github.com/ART-Laus/orbis-hub
cd orbis-hub
export ORBIS_HUB_BACKEND="$PWD/scripts/orbis-hub"
quickshell -p .
```

The clone path still needs `filee-cli` 2.5.0 (plus `yt-dlp`, `ffmpeg` and the
format tools you use). The flake is the supported way to get all of them.

### Thunar / hotkey integration

```sh
# Files passed explicitly:
orbis-hub-open %F

# Global hotkey: uses clipboard files/URL or the recent Thunar selection:
orbis-hub-open
```

`orbis-hub-open` writes the context file and then calls the running Quickshell
instance. It targets the same `--path` as the flake host; set `ORBIS_NO_IPC=1`
to only write the context and open it from the demo pill.

## Configuration

`config/Theme.qml` reads:

| Variable | Default | Purpose |
|---|---|---|
| `ORBIS_HUB_BACKEND` | `orbis-hub` | Backend binary |
| `ORBIS_CONTEXT` | `$XDG_STATE_HOME/orbis-hub/context.json` | Selection context |
| `ORBIS_DOWNLOAD_DIR` | `~/Downloads` | yt-dlp destination |
| `ORBIS_HYPRCTL` | `hyprctl` | Hyprland control binary |
| `XDG_STATE_HOME` | `~/.local/state` | State root |

Backend overrides: `FILEE_CLI`, `YTDLP`, `WLPASTE`, `HYPRCTL`.

## Layout

```text
orbis/       QML donut (mirrored from bar/shell/orbis)
hub/         Python bridge + profiles (mirrored from bar/orbis-hub)
scripts/     non-Nix backend wrapper
config/      Theme and settings singletons for the demo host
shell.qml    demo host with the Orbis pill
```

## License

MIT. See [LICENSE](LICENSE). Filee is MIT and is downloaded from its own
releases at build time; it is not vendored here. Filee's own assets and
third-party engines keep their upstream licenses.
