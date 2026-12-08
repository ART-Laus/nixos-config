# Standalone component repositories

These directories are the **host overlays** for the public, standalone versions
of finished Project Orpheus components. The system repository
(`ART-Laus/nixos-config`) remains the source of truth; this folder only adds the
packaging needed to run each component outside the full desktop.

| Repository | Component sources | Overlay |
|---|---|---|
| `verdant-notifications` | `home/features/desktop/bar/shell/notifications` | demo bar + inbox popup |
| `orpheus-player` | `home/features/desktop/bar/shell/music` | demo bar with the player |
| `app-center` | `home/features/desktop/app-center/{shell,backend}` | scope host |
| `verdant-clipboard` | `home/features/desktop/clipboard/{shell,backend}` | scope host + HM module |
| `orbis-hub` | `home/features/desktop/bar/shell/orbis` + `.../bar/orbis-hub` | demo pill + package |

## How it works

`publish.sh` builds each repository in `~/publish/<name>`:

1. On first run it creates a local repository, imports the component with
   `git subtree add` so the original commits are preserved, then commits the
   overlay.
2. On every run it mirrors the current component sources into their module
   directories, refreshes the shared `config/` and `components/` files, and
   commits a snapshot named `Sync from nixos-config @ <sha>`.

The standalone repositories are **mirrors**. Edit code here or in the
component folders, then rerun the script; do not edit the generated checkouts
unless you are also prepared to lose the change.

## Publish

```sh
gh auth login
./publish/publish.sh --push
```

The script creates missing public repositories under `ART-Laus` and pushes
`main`. Without `--push` everything stays local in `~/publish`.

## Shared host files

- `shared/config/Theme.qml` — the same Verdant tokens as the Nix-generated
  theme, with environment-driven runtime paths.
- `shared/config/Settings.qml`, `shared/config/UIState.qml` — the singletons
  components expect from `qs.config`.
- `shared/components/{Pill,Glass}.qml` — the two shared widgets used by the
  notification, player and Orbis surfaces.
- `shared/LICENSE` — MIT.

## Adding a component

1. Add an overlay directory with `README.md`, `flake.nix`, `shell.qml`,
   `.gitignore`, and any extra config.
2. Add a case to `modules_for` and `description_for`.
3. Add the repository name to the `REPOS` array.
4. Run the script with `ALLOW_DIRTY=1` while iterating locally.
