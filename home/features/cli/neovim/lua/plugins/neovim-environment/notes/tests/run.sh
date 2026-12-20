#!/usr/bin/env bash
# notes/tests/run.sh — run the Notes specs against the *source* Lua
# (extracted from the .nix modules), not against the deployed store copy.
#
# Usage: bash notes/tests/run.sh
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
src="$(dirname "$here")"
runtime="$(mktemp -d)"
trap 'rm -rf "$runtime"' EXIT

mkdir -p "$runtime/lua/notes"

python3 - "$src" "$runtime/lua/notes" <<'PY'
import pathlib, re, sys

src = pathlib.Path(sys.argv[1])
dst = pathlib.Path(sys.argv[2])

pattern = re.compile(
    r'home\.file\."\.config/nvim/lua/notes/([^"\']+)\.lua"\.text\s*=\s*\'\'(.*?)\'\';',
    re.S,
)

count = 0
for nix in sorted(src.glob("*.nix")):
    m = pattern.search(nix.read_text())
    if not m:
        continue
    name, text = m.group(1), m.group(2)
    text = text.replace("''${", "${").replace("'''", "''")
    (dst / f"{name}.lua").write_text(text + "\n")
    count += 1

print(f"extracted {count} lua modules from {src}")
PY

nvim --headless --clean \
  --cmd "set runtimepath+=$runtime" \
  -l "$here/spec.lua"
nvim --headless --clean \
  --cmd "set runtimepath+=$runtime" \
  -l "$here/spec2.lua"
nvim --headless --clean --cmd "set runtimepath^=$runtime" -l "$here/workflow.lua"
nvim --headless --clean --cmd "set runtimepath^=$runtime" -l "$here/render_spec.lua"
for spec in media_spec media_player_spec media_renderer_spec media_workflow; do
  nvim --headless --clean --cmd "set runtimepath^=$runtime" -l "$here/$spec.lua"
done
