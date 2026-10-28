#!/usr/bin/env bash
# pc_figure.sh <player_sprites/pc_*.png>: an AI token's rigged 3D figure. The GPU server (FIGURE_HOST, default darkllm)
# makes the mesh (Hunyuan3D-2, the token used as the front view), this PC rigs it (Blender: idle/walk/attack/hit/death).
# Output: BASE/_figures/player_sprites/<stem>.glb and BASE/_figures_rigged/player_sprites/<stem>.glb.
# The app runs it for every new token when DND_FIGURE_CMD points here. Log: BASE/_figures/pc_figure.log.
set -euo pipefail
TOKEN=$(realpath "$1")
STEM=$(basename "$TOKEN" .png)
BASE=$(cd "$(dirname "$0")/../../.." && pwd)
HOST=${FIGURE_HOST:-darkllm}
REMOTE=opt/mini3d
RIG=${DND_RIG_DIR:-$HOME/.local/share/dnd_rig}
mkdir -p "$BASE/_figures/player_sprites" "$BASE/_figures_rigged/player_sprites"
exec >>"$BASE/_figures/pc_figure.log" 2>&1
echo "== $(date -Is) $STEM"

# One run per token at a time; a newer token for the same character waits its turn.
exec 9>"$BASE/_figures/.pc_figure.lock"
flock 9

scp -q "$TOKEN" "$HOST:$REMOTE/player_sprites/$STEM.png"
ssh "$HOST" bash -s -- "$STEM" <<'REMOTE_EOF'
set -euo pipefail
STEM=$1
cd ~/opt/mini3d
exec 8>.gpu.lock   # shared with runner.py: one figure on the GPU at a time
flock 8
rm -f "views/player_sprites/$STEM.png" "figures/player_sprites/$STEM.glb"
printf '[{"src": "player_sprites/%s.png", "folder": "player_sprites", "stem": "%s", "kind": "keep", "what": "a character"}]' \
	"$STEM" "$STEM" > "jobs_$STEM.json"
curl -s -X POST localhost:8080/api/models/unload >/dev/null || true   # llama-swap reloads on its next request
export TORCH_ROCM_AOTRITON_ENABLE_EXPERIMENTAL=1
(source venv_edit/bin/activate && python views.py "jobs_$STEM.json" . views)
(source venv/bin/activate && python figs3d.py "jobs_$STEM.json" views figures)
rm -f "jobs_$STEM.json"
test -s "figures/player_sprites/$STEM.glb"
REMOTE_EOF
scp -q "$HOST:$REMOTE/figures/player_sprites/$STEM.glb" "$BASE/_figures/player_sprites/$STEM.glb.part"
mv "$BASE/_figures/player_sprites/$STEM.glb.part" "$BASE/_figures/player_sprites/$STEM.glb"

OUT="$BASE/_figures_rigged/player_sprites/$STEM.glb"
"$RIG/venv_rig/bin/python" -I "$RIG/rig_figure.py" "$BASE/_figures/player_sprites/$STEM.glb" "$OUT.part.glb" \
	"$BASE/_figures/player_sprites/${STEM}_rig" qa --kind=humanoid --head=S
mv "$OUT.part.glb" "$OUT"
echo "== $(date -Is) $STEM done: $OUT"
