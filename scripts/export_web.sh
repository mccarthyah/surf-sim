#!/usr/bin/env bash
# Export the Web build (no-threads variant, matching the template pulled
# from Google Drive). Requires the Godot 4.8 binary in tools/ and the web
# template installed under ~/.local/share/godot/export_templates/4.8.stable/
# — see README.md ("Godot pull") for both steps.
set -euo pipefail
cd "$(dirname "$0")/.."

GODOT="${GODOT:-tools/godot-4.8/Godot_v4.8-stable_linux.x86_64}"
if [[ ! -x "$GODOT" ]]; then
  echo "Godot binary not found at $GODOT" >&2
  echo "Set GODOT=/path/to/godot or re-pull it per README." >&2
  exit 1
fi

mkdir -p build/web
"$GODOT" --headless --path . --export-release "Web" "$PWD/build/web/index.html"
rm -f build/web/*.import ## Godot re-imports exported pngs as project assets; drop those sidecars
echo "Web build written to build/web/index.html"
echo "Serve it with:  python3 -m http.server 8000 --bind 0.0.0.0 -d build/web"
