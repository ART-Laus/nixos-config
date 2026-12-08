#!/usr/bin/env bash
# Publish the standalone component repositories from nixos-config.
#
# The system repository stays the source of truth.  This script rebuilds each
# standalone checkout from:
#   1. the component sources in nixos-config (with their original history,
#      imported once with `git subtree add`), and
#   2. the host overlay in publish/<repo>/ (README, flake, demo shell, config).
#
# Usage:
#   ./publish/publish.sh            # rebuild local checkouts in ~/publish
#   ./publish/publish.sh --push     # rebuild, create missing GitHub repos, push
#
# Environment:
#   PUBLISH_ROOT   where the standalone checkouts live (default ~/publish)
#   GITHUB_ORG     GitHub owner (default ART-Laus)
#   REMOTE_BASE    git remote prefix (default git@github.com:$GITHUB_ORG)
#   ALLOW_DIRTY=1  do not require a clean nixos-config worktree
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PUBLISH_ROOT="${PUBLISH_ROOT:-$HOME/publish}"
GITHUB_ORG="${GITHUB_ORG:-ART-Laus}"
REMOTE_BASE="${REMOTE_BASE:-git@github.com:$GITHUB_ORG}"
PUSH=0

for arg in "$@"; do
  case "$arg" in
    --push) PUSH=1 ;;
    -h|--help) sed -n '2,22p' "$0"; exit 0 ;;
    *) echo "unknown argument: $arg" >&2; exit 2 ;;
  esac
done

if [ "${ALLOW_DIRTY:-0}" != "1" ] && [ -n "$(git -C "$ROOT" status --porcelain)" ]; then
  echo "nixos-config has uncommitted changes; commit them first or set ALLOW_DIRTY=1" >&2
  exit 1
fi

SOURCE_SHA="$(git -C "$ROOT" rev-parse --short HEAD)"

modules_for() {
  case "$1" in
    verdant-notifications)
      echo "notifications|home/features/desktop/bar/shell/notifications|" ;;
    orpheus-player)
      echo "music|home/features/desktop/bar/shell/music|" ;;
    app-center)
      echo "appcenter|home/features/desktop/app-center/shell|"
      echo "backend|home/features/desktop/app-center/backend|" ;;
    verdant-clipboard)
      echo "clipboard|home/features/desktop/clipboard/shell|"
      echo "backend|home/features/desktop/clipboard/backend|"
      echo "tests|home/features/desktop/clipboard/tests|" ;;
    orbis-hub)
      echo "orbis|home/features/desktop/bar/shell/orbis|"
      echo "hub|home/features/desktop/bar/orbis-hub|default.nix" ;;
    *)
      echo "unknown repository: $1" >&2
      return 1 ;;
  esac
}

description_for() {
  case "$1" in
    verdant-notifications) echo "A Quickshell notification center and persistent inbox for Wayland" ;;
    orpheus-player) echo "Orpheus Player — a Quickshell music bar and library for the Orpheus daemon" ;;
    app-center) echo "A Quickshell application manager and process monitor for Hyprland" ;;
    verdant-clipboard) echo "A persistent Wayland clipboard manager with a Quickshell UI" ;;
    orbis-hub) echo "Orbis — a radial file conversion menu for Wayland, powered by Filee" ;;
  esac
}

split_module() {
  local name="$1" prefix="$2" src="$3"
  local branch="split/publish-$name-$prefix"
  git -C "$ROOT" branch -D "$branch" >/dev/null 2>&1 || true
  git -C "$ROOT" subtree split -P "$src" -b "$branch" >/dev/null 2>&1
  printf '%s\n' "$branch"
}

sync_worktree() {
  local name="$1" work="$2" overlay="$ROOT/publish/$name"
  local -a excludes=(--exclude=.git --exclude=__pycache__ --exclude='*.pyc')

  while IFS='|' read -r prefix src extra_exclude; do
    [ -n "$prefix" ] || continue
    excludes+=(--exclude="/$prefix/")
  done < <(modules_for "$name")

  # Host overlay: README, flake, shell.qml, per-repo config.
  rsync -a --delete "${excludes[@]}" "$overlay/" "$work/"

  # Component sources (and their mirrored history) land in their module dirs.
  while IFS='|' read -r prefix src extra_exclude; do
    [ -n "$prefix" ] || continue
    local -a extra=(--exclude=__pycache__ --exclude='*.pyc')
    [ -n "$extra_exclude" ] && extra+=(--exclude="$extra_exclude")
    mkdir -p "$work/$prefix"
    rsync -a --delete "${extra[@]}" "$ROOT/$src/" "$work/$prefix/"
    # Files excluded on purpose are not deleted by rsync; remove a stale copy
    # imported by the first subtree add.
    [ -n "$extra_exclude" ] && rm -f "$work/$prefix/$extra_exclude"
  done < <(modules_for "$name")

  # Shared singletons and components, shared by every host.
  mkdir -p "$work/config" "$work/components"
  cp "$ROOT/publish/shared/config/Theme.qml" "$work/config/Theme.qml"
  cp "$ROOT/publish/shared/config/Settings.qml" "$work/config/Settings.qml"
  cp "$ROOT/publish/shared/config/UIState.qml" "$work/config/UIState.qml"
  cp "$ROOT/publish/shared/components/Pill.qml" "$work/components/Pill.qml"
  cp "$ROOT/publish/shared/components/Glass.qml" "$work/components/Glass.qml"
  [ -f "$work/config/qmldir" ] || cp "$ROOT/publish/shared/config/qmldir" "$work/config/qmldir"
  [ -f "$work/components/qmldir" ] || cp "$ROOT/publish/shared/components/qmldir" "$work/components/qmldir"
  cp "$ROOT/publish/shared/LICENSE" "$work/LICENSE"

  # App Center keeps its two config singletons next to Theme/Settings/UIState
  # because the component imports them through qs.config.
  if [ "$name" = "app-center" ]; then
    cp "$work/appcenter/config/AppSettings.qml" "$work/config/AppSettings.qml"
    cp "$work/appcenter/config/AppState.qml" "$work/config/AppState.qml"
  fi
}

commit_if_changed() {
  local work="$1" message="$2"
  if [ -n "$(git -C "$work" status --porcelain)" ]; then
    git -C "$work" add -A
    git -C "$work" commit -qm "$message"
    echo "  committed: $message"
  else
    echo "  no changes"
  fi
}

publish_repo() {
  local name="$1"
  local work="$PUBLISH_ROOT/$name"
  local overlay="$ROOT/publish/$name"

  echo "==> $name"

  if [ ! -d "$work/.git" ]; then
    echo "  initializing $work"
    mkdir -p "$work"
    git -C "$work" init -q -b main
    git -C "$work" remote add origin "$REMOTE_BASE/$name.git" 2>/dev/null || true

    printf 'result\nresult-*\n.direnv\n.envrc\n*.log\n' > "$work/.gitignore"
    git -C "$work" add .gitignore
    git -C "$work" commit -qm "Initial commit"

    git -C "$work" remote remove nixos >/dev/null 2>&1 || true
    git -C "$work" remote add nixos "$ROOT"

    while IFS='|' read -r prefix src extra_exclude; do
      [ -n "$prefix" ] || continue
      local branch
      branch="$(split_module "$name" "$prefix" "$src")"
      git -C "$work" fetch -q nixos "$branch"
      git -C "$work" subtree add --prefix="$prefix" nixos "$branch" >/dev/null
      echo "  imported $src -> $prefix/"
    done < <(modules_for "$name")
  fi

  git -C "$work" remote set-url origin "$REMOTE_BASE/$name.git"

  # New modules can be added to an existing checkout without recreating it.
  while IFS='|' read -r prefix src extra_exclude; do
    [ -n "$prefix" ] || continue
    if [ ! -e "$work/$prefix" ]; then
      local branch
      branch="$(split_module "$name" "$prefix" "$src")"
      git -C "$work" fetch -q nixos "$branch"
      git -C "$work" subtree add --prefix="$prefix" nixos "$branch" >/dev/null
      echo "  imported $src -> $prefix/"
    fi
  done < <(modules_for "$name")

  sync_worktree "$name" "$work"
  commit_if_changed "$work" "Sync from nixos-config @ $SOURCE_SHA"

  if [ "$PUSH" = "1" ]; then
    if ! command -v gh >/dev/null 2>&1; then
      echo "gh is not installed; cannot create the remote" >&2
      return 1
    fi
    if ! gh auth status >/dev/null 2>&1; then
      echo "gh is not authenticated; run 'gh auth login' first" >&2
      return 1
    fi

    if ! gh repo view "$GITHUB_ORG/$name" >/dev/null 2>&1; then
      gh repo create "$GITHUB_ORG/$name" --public --description "$(description_for "$name")"
    fi

    git -C "$work" push -u origin main
  fi
}

REPOS=(
  verdant-notifications
  orpheus-player
  app-center
  verdant-clipboard
  orbis-hub
)

mkdir -p "$PUBLISH_ROOT"
for repo in "${REPOS[@]}"; do
  publish_repo "$repo"
done

echo
echo "Done. Checkouts: $PUBLISH_ROOT"
if [ "$PUSH" != "1" ]; then
  echo "Run '$0 --push' after 'gh auth login' to create and push the GitHub repos."
fi
