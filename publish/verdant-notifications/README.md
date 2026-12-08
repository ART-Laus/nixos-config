# Verdant Notifications

A notification center and inbox for Wayland desktops, built with
[Quickshell](https://quickshell.org/). It implements the
`org.freedesktop.Notifications` service directly, keeps a persistent history on
disk, groups notifications by application, and never drops rows implicitly.

This repository is a standalone mirror of the notification component from
[Project Orpheus](https://github.com/ART-Laus/-Project_Orpheus) /
`ART-Laus/nixos-config`. The component sources are identical; the small
`shell.qml` and `config/` here are a demo host so the module can run outside the
full desktop configuration.

## Features

- Quickshell `NotificationServer` with actions, inline reply, images, markup
  and persistence.
- Durable `history.json`, `state.json` and `rules.json` under
  `$XDG_DATA_HOME/quickshell/notifications`.
- Inbox model with unread/archived/dismissed states, search and application
  grouping.
- Popup panel anchored to a compact pill, with a Nerd Font glyph and unread
  badge.

## Requirements

- A Wayland compositor.
- Quickshell (the flake pins `nixos-unstable`).
- `JetBrainsMono Nerd Font` for the icon glyphs (any Nerd Font works if you
  change `Theme.fontFamily`).

## Run

With Nix:

```sh
nix run github:ART-Laus/verdant-notifications
```

From a clone:

```sh
git clone https://github.com/ART-Laus/verdant-notifications
cd verdant-notifications
quickshell -p .
```

The first start creates the data directory. Notifications from other
applications are then captured by this process, so stop any other notification
daemon (dunst, mako, swaync) first.

The demo bar shows the notification pill in the top-left corner. Click it to
open the inbox; the panel closes with Escape or by clicking outside.

## Configuration

Paths are read from the environment by `config/Theme.qml`:

| Variable | Default | Purpose |
|---|---|---|
| `XDG_DATA_HOME` | `~/.local/share` | Root for notification history |
| `VERDANT_MKDIR` | `mkdir` | `mkdir` binary used to create the data root |

The visual palette lives in `config/Theme.qml`; component-specific colors are
in `notifications/NotificationTokens.qml`.

## Layout

```text
notifications/   component sources (mirrored from nixos-config)
config/          Theme, Settings and UIState singletons for the demo host
components/      Pill and Glass used by the pill
shell.qml        demo bar + popup host
```

## License

MIT. See [LICENSE](LICENSE). Nerd Font glyphs come from the font, not from this
repository. The component was extracted from the author's personal desktop
configuration; the standalone host is new code under the same license.
