# App Center

A Quickshell application launcher and process manager for Hyprland, with a
fuzzy search, usage ranking, live CPU/memory totals and per-process details.

This repository is a standalone mirror of the App Center component from
`ART-Laus/nixos-config`. The component sources are identical; `shell.qml` and
`config/` are a demo host.

## Features

- Application grid with fuzzy search and launch-frequency ranking
  (`core/UsageStore.qml`, `core/Ranking.qml`).
- Live process list backed by a small Python/psutil daemon over stdin/stdout.
- Process details, termination confirmation and a "new process" dialog.
- Bottom-edge hover trigger plus `appCenter` IPC for a keyboard shortcut.
- Persistent usage statistics at `$XDG_DATA_HOME/quickshell/app-center/usage.json`.
- Optional Hyprland window tracking (`services/WindowTracking.qml`).

## Requirements

- A Wayland compositor; full functionality assumes Hyprland (`hyprctl`).
- Quickshell.
- Python 3 with `psutil` (provided by the flake).
- `JetBrainsMono Nerd Font` for icons.

## Run

```sh
nix run github:ART-Laus/app-center
```

or:

```sh
git clone https://github.com/ART-Laus/app-center
cd app-center
python3 -m pip install --user psutil
export APPCENTER_PROCESS_MONITOR="$PWD/scripts/appcenter-process-monitor"
quickshell -p .
```

The demo host only mounts the `AppCenter` scope. Hover the bottom edge of the
screen to reveal the panel, or call the `appCenter` IPC target:

```sh
# from the checkout
qs ipc -p . call appCenter toggle

# if the checkout is installed as ~/.config/quickshell/app-center
qs ipc -c app-center call appCenter toggle
```

Typical Hyprland binding:

```ini
bind = SUPER, A, exec, qs ipc -c app-center call appCenter toggle
```

## Configuration

`config/AppSettings.qml` contains the panel geometry, animation and process
polling interval. Runtime paths are read from the environment by
`config/Theme.qml`:

| Variable | Default | Purpose |
|---|---|---|
| `XDG_DATA_HOME` | `~/.local/share` | Usage statistics root |
| `APPCENTER_PROCESS_MONITOR` | `appcenter-process-monitor` | Process backend binary |
| `VERDANT_MKDIR` | `mkdir` | Used by the shared host |

## Layout

```text
appcenter/     component sources (mirrored from app-center/shell)
backend/       process monitor (mirrored from app-center/backend)
scripts/       non-Nix wrapper for the process monitor
config/        Theme, Settings, UIState, AppSettings, AppState
components/    Pill and Glass
shell.qml      demo host
```

`config/AppSettings.qml` and `config/AppState.qml` are copied from
`appcenter/config/` by the publish script so they are available under the
`qs.config` module Quickshell expects.

## License

MIT. See [LICENSE](LICENSE).
