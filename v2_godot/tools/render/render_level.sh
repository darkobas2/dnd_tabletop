#!/bin/bash
# A generated level rendered in Blender and saved into map_library/Generated as a map:
#   tools/render/render_level.sh <seed> [WxH] [--cave] [--px=100] [--samples=64]
# DND_BPY: a Python with Blender's bpy module (default ~/.local/share/dnd_rig/venv_rig/bin/python).
set -e
cd "$(dirname "$0")/../.."
SEED=${1:?seed}; shift
SIZE=30x22
if [[ "$1" =~ ^[0-9]+x[0-9]+$ ]]; then SIZE=$1; shift; fi
CAVE=""; PX=100; SAMPLES=64
for a in "$@"; do
  case $a in
    --cave) CAVE=--cave ;;
    --px=*) PX=${a#--px=} ;;
    --samples=*) SAMPLES=${a#--samples=} ;;
  esac
done
BPY=${DND_BPY:-$HOME/.local/share/dnd_rig/venv_rig/bin/python}
JSON=$(mktemp --suffix=.json)
godot --headless --path . -s res://tools/render/export_level.gd -- --seed="$SEED" --size="$SIZE" $CAVE --install --px="$PX" --out="$JSON" | grep export_level
PNG=$(python3 -c "import json,sys; print(json.load(open(sys.argv[1]))['png'])" "$JSON")
"$BPY" tools/render/render_level.py "$JSON" "$PNG" --px="$PX" --samples="$SAMPLES" | grep -E "Saved|Error" || true
rm -f "$JSON"
echo "rendered: $PNG"
