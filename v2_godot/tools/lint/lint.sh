#!/usr/bin/env bash
# Strict GDScript lint: a temp copy of the project with every warning promoted to an error, compiled after the
# autoloads exist (so scripts using `Session` are checked; `godot --check-only -s` cannot).
# Also fails on a name from an official adventure or setting anywhere in the project (it is public).
# Usage: tools/lint/lint.sh [res://path.gd ...]   (default: every .gd under src, tests, tools; GODOT=<binary>)
# Exit 0 clean, 1 problems, 2 setup error. Never touches the project or user://.
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# Whole words, any case. Campaigns of the DM's own books live in the git-ignored BASE/campaigns, never here.
OFFICIAL_NAMES='Phandelver|Phandalin|Cragmaw|Klarg|Sildar|Hallwinter|Gundren|Rockseeker|Redbrands?|Wave Echo|Lost Mine|LMOP'
OFFICIAL_NAMES+='|Stonehill|Glasstaff|Tresendar|Thundertree|Venomfang|Nezznar|Harbin Wester|Wyvern Tor|Old Owl Well|Conyberry'
OFFICIAL_NAMES+='|Goblin Arrows|Barthen|Neverwinter|Waterdeep|Baldur.s Gate|Barovia|Ravenloft|Strahd|Icewind Dale|Chult'
OFFICIAL_NAMES+='|Faer[uû]n|Forgotten Realms|Sword Coast|Greyhawk|Eberron|Dragonlance|Krynn|Spelljammer|Planescape'
OFFICIAL_NAMES+='|Menzoberranzan|Candlekeep|Saltmarsh|Avernus|Elturel|Pinebrook|Stormwreck|Frostmaiden|Witchlight|Netherdeep'
OFFICIAL_NAMES+='|Elminster|Drizzt|Mordenkainen|Xanathar|Acererak|Vecna|Tiamat|Icespire|DOIP|Yawning Portal|Undermountain'
OFFICIAL_NAMES+='|Halaster|Dragon Heist|Mad Mage|Tomb of Annihilation|Hoard of the Dragon Queen|Out of the Abyss|Storm King.s Thunder'
OFFICIAL_NAMES+='|Princes of the Apocalypse|Radiant Citadel|Golden Vault|Shattered Obelisk|Xaryxis|Hommlet|Temple of Elemental Evil'
OFFICIAL_NAMES+='|Tomb of Horrors|Barrier Peaks|Isle of Dread|Sunless Citadel|Forge of Fury|Keep on the Borderlands'
NAMES="$(cd "$DIR" && grep -rnIiwE --exclude-dir=.godot --exclude-dir=.git --exclude=lint.sh "$OFFICIAL_NAMES" . 2>/dev/null | sed 's#^\./#OFFICIAL NAME: #')"
GODOT_BIN="${GODOT:-godot}"
command -v "$GODOT_BIN" >/dev/null 2>&1 || { echo "lint.sh: '$GODOT_BIN' not found" >&2; exit 2; }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/v2lint.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/proj" "$TMP/xdg"
cp -r "$DIR"/. "$TMP/proj"/ && rm -rf "$TMP/proj/.godot"
{
	printf '\n[debug]\n\n'
	for n in unassigned_variable unassigned_variable_op_assign unused_variable unused_local_constant \
		unused_private_class_variable unused_parameter unused_signal shadowed_variable \
		shadowed_variable_base_class shadowed_global_identifier unreachable_code unreachable_pattern \
		standalone_expression standalone_ternary incompatible_ternary unsafe_void_return \
		static_called_on_instance redundant_static_unload redundant_await assert_always_true \
		assert_always_false integer_division narrowing_conversion int_as_enum_without_cast \
		int_as_enum_without_match enum_variable_without_default empty_file deprecated_keyword \
		confusable_identifier confusable_local_declaration confusable_local_usage \
		confusable_capture_reassignment confusable_temporary_modification property_used_as_function \
		constant_used_as_function function_used_as_property inference_on_variant native_method_override \
		get_node_default_without_onready onready_with_export missing_tool; do
		printf 'gdscript/warnings/%s=2\n' "$n"
	done
} >> "$TMP/proj/project.godot"
cd "$TMP/proj" || exit 2
export XDG_DATA_HOME="$TMP/xdg"
unset GEMINI_API_KEY
export GEMINI_BASE_URL="http://127.0.0.1:9/v1beta" VEO_BASE_URL="http://127.0.0.1:9/v1beta"
timeout 300 "$GODOT_BIN" --headless --path . --import >/dev/null 2>&1
if [[ $# -gt 0 ]]; then
	FILES=("$@")
else
	mapfile -t FILES < <(find src tests tools -name '*.gd' 2>/dev/null | sort | sed 's#^#res://#')
fi
OUT="$(timeout 600 "$GODOT_BIN" --headless --path . -s res://tools/lint/lint_runner.gd -- "${FILES[@]}" 2>&1)"
PROBLEMS="$(grep -E -A1 'SCRIPT ERROR|LINT-FAIL' <<<"$OUT" | grep -v '^--$' | sed "s#$TMP/proj/##g")"
N=$(grep -cE 'SCRIPT ERROR|LINT-FAIL' <<<"$OUT")
[[ -n "$PROBLEMS" ]] && echo "$PROBLEMS"
if [[ -n "$NAMES" ]]; then
	echo "$NAMES"
	N=$((N + $(grep -c '' <<<"$NAMES")))
fi
echo "lint: ${#FILES[@]} scripts, $N problem(s)"
[[ $N -eq 0 ]]
