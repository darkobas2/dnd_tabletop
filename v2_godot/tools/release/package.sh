#!/usr/bin/env bash
# Exports the Linux and Windows builds and zips each with the public asset folders as committed (never the DM's
# working copy of map_library). Output: _build/5e-Tabletop-<version>-{linux,windows}.zip at the repo root.
set -euo pipefail
cd "$(dirname "$0")/../../.."
ROOT=$PWD
VERSION=${1:-$(git describe --tags --always)}
OUT=$ROOT/_build
ASSETS=(map_library monster_tokens summon_tokens player_sprites)
rm -rf "$OUT" && mkdir -p "$OUT/linux" "$OUT/windows" "$OUT/assets"
git archive HEAD "${ASSETS[@]}" | tar -x -C "$OUT/assets"
rm -f "$OUT"/assets/player_sprites/pc_*.png

godot --headless --path v2_godot --import >/dev/null 2>&1
godot --headless --path v2_godot --export-release Linux "$OUT/linux/5e-Tabletop.x86_64"
godot --headless --path v2_godot --export-release Windows "$OUT/windows/5e-Tabletop.exe"

for os in linux windows; do
	cp -r "$OUT"/assets/* "$OUT/$os/"
	mkdir -p "$OUT/$os/data" && cp -r v2_godot/data/kits "$OUT/$os/data/"   # .gdignore'd: read from disk
	cp v2_godot/data/rules/ATTRIBUTION.md "$OUT/$os/" 2>/dev/null || true
	(cd "$OUT/$os" && zip -qr9 "$OUT/5e-Tabletop-$VERSION-$os.zip" .)
done
(cd "$OUT" && sha256sum 5e-Tabletop-*.zip > SHA256SUMS && ls -lh 5e-Tabletop-*.zip)
