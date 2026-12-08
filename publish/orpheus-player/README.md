# Orpheus Player

The music surface of [Project Orpheus](https://github.com/ART-Laus/-Project_Orpheus):
a compact ambient pill, a player popover and a full library browser, all built
with [Quickshell](https://quickshell.org/).

This repository is a standalone mirror of the player component from
`ART-Laus/nixos-config`. The QML sources are identical; `shell.qml` and
`config/` are a small demo host.

## Surfaces

1. **Ambient widget** — always-visible pill with artwork, title and playback
   state.
2. **Player popover** — transport, seek bar, queue preview and favorite/star.
3. **Music library** — search across the local library, album and artist
   views, track details, queue actions.

No audio, Navidrome or library logic lives in QML. Every read and write is a
typed call through `MusicState` → `orpheus-ipc` → the Orpheus daemon.

## Requirements

- Hyprland (the popups use `HyprlandFocusGrab` and `hyprctl` for focus and
  cursor handling).
- Quickshell.
- A running Orpheus daemon exposing
  `$XDG_RUNTIME_DIR/orpheus/coordinator.sock`, with `orpheus-ipc` on `PATH`.
- `JetBrainsMono Nerd Font` for icons. Bricolage Grotesque is bundled under
  `music/assets/` and loaded at runtime.

Without the daemon the UI still starts and reports a disconnected/error state;
it does not fall back to MPRIS or another player.

## Run

```sh
nix run github:ART-Laus/orpheus-player
```

or:

```sh
git clone https://github.com/ART-Laus/orpheus-player
cd orpheus-player
quickshell -p .
```

The demo bar places `IslandCenter` at the top of the screen. Click the pill to
open the player; the library button opens the full browser. All popups are
owned by the component itself, so no other bar is required.

## Configuration

| Variable | Default | Purpose |
|---|---|---|
| `XDG_RUNTIME_DIR` | — | Base for the Orpheus coordinator socket |
| `ORPHEUS_SOCKET` | `$XDG_RUNTIME_DIR/orpheus/coordinator.sock` | Reserved for wrappers |
| `VERDANT_MKDIR` | `mkdir` | Not used by the player; set by the flake wrapper for the shared host |

Colors and spacing come from `config/Theme.qml` and the component's own
`music/MusicTheme.qml`.

## Layout

```text
music/        component sources (mirrored from nixos-config)
config/       Theme, Settings and UIState singletons for the demo host
components/   Pill and Glass used by the compact surface
shell.qml     demo bar host
```

## License

MIT. See [LICENSE](LICENSE). Bricolage Grotesque is distributed under the SIL
Open Font License; see `music/assets/OFL.txt`.
