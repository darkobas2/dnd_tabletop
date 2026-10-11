class_name TokenDisplay
extends RefCounted

## How creature art is shown on the 2D table, the 3D table and in the browser: the remembered "Token outline" mode and
## 3D "Mini size", and the size rules (a size class sizes the drawn part of the art, token_scale only nudges it).

## Views follow setting changes: changed(&"outline"), changed(&"mini_size") or changed(&"figures").
class Events extends RefCounted:
	signal changed(what: StringName)


const OUTLINE_LABELS := {TokenArt.OUTLINE_THIN: "Thin black", TokenArt.OUTLINE_NONE: "None",
	TokenArt.OUTLINE_ORIGINAL: "Original (white sticker)"}
const SETTING_OUTLINE := "token_outline"
const SETTING_MINI_SIZE := "mini_size_3d"
## 3D: a token with a TokenFigures file shows it instead of the flat standee art.
const SETTING_FIGURES := "figures_3d"
## 3D: minis hop, lunge, topple and breathe.
const SETTING_ANIMATED := "minis_animated"
const MINI_SIZE_MIN := 70
const MINI_SIZE_MAX := 130

enum { TINY, SMALL, MEDIUM, LARGE, HUGE, GARGANTUAN }
const CLASS_KEYS: PackedStringArray = ["tiny", "small", "medium", "large", "huge", "gargantuan"]
## 2D: longest side of the drawn part in cells, per size class.
const CONTENT_2D: Array[float] = [0.5, 0.85, 0.85, 1.7, 2.55, 3.4]
## 3D: figure height and width limit in cells, base radius in cells.
const MINI_HEIGHT: Array[float] = [0.65, 1.0, 1.3, 2.2, 3.0, 3.8]
const MINI_WIDTH: Array[float] = [0.6, 0.9, 1.0, 1.9, 2.8, 3.7]
const BASE_RADIUS: Array[float] = [0.28, 0.4, 0.4, 0.9, 1.4, 1.9]
## V1 drew familiars at 50 %: up to this token_scale a Medium/unknown NPC counts as Tiny.
const TINY_SCALE := 0.6
const NUDGE_MIN := 0.8
const NUDGE_MAX := 1.25
## token_scale above 100 % grows the art at this rate only.
const NUDGE_UP_GAIN := 0.1
## V1's browser client draws token art into a square of 0.84 cells × token_scale.
const WEB_TOKEN_CELLS := 0.84

static var events := Events.new()


static func outline_mode() -> StringName:
	var s := _session()
	var v := StringName(str(s.call("get_setting", SETTING_OUTLINE, String(TokenArt.OUTLINE_THIN)))) if s != null else TokenArt.OUTLINE_THIN
	return v if TokenArt.OUTLINE_MODES.has(v) else TokenArt.OUTLINE_THIN


## Remembered in user://settings.cfg; open views reload their art.
static func set_outline_mode(mode: StringName) -> void:
	if not TokenArt.OUTLINE_MODES.has(mode) or mode == outline_mode():
		return
	var s := _session()
	if s != null:
		s.call("set_setting", SETTING_OUTLINE, String(mode))
	TokenArt.keep_only_mode(mode)
	events.changed.emit(&"outline")


## 3D figure size in percent (MINI_SIZE_MIN..MINI_SIZE_MAX).
static func mini_size_percent() -> int:
	var s := _session()
	return clampi(int(s.call("get_setting", SETTING_MINI_SIZE, 100)) if s != null else 100, MINI_SIZE_MIN, MINI_SIZE_MAX)


static func mini_size() -> float:
	return mini_size_percent() / 100.0


static func set_mini_size_percent(percent: int) -> void:
	percent = clampi(percent, MINI_SIZE_MIN, MINI_SIZE_MAX)
	if percent == mini_size_percent():
		return
	var s := _session()
	if s != null:
		s.call("set_setting", SETTING_MINI_SIZE, percent)
	events.changed.emit(&"mini_size")


static func figures_enabled() -> bool:
	var s := _session()
	return bool(s.call("get_setting", SETTING_FIGURES, true)) if s != null else true


static func set_figures_enabled(on: bool) -> void:
	if on == figures_enabled():
		return
	var s := _session()
	if s != null:
		s.call("set_setting", SETTING_FIGURES, on)
	events.changed.emit(&"figures")


static func animated() -> bool:
	var s := _session()
	return bool(s.call("get_setting", SETTING_ANIMATED, true)) if s != null else true


static func set_animated(on: bool) -> void:
	if on == animated():
		return
	var s := _session()
	if s != null:
		s.call("set_setting", SETTING_ANIMATED, on)
	events.changed.emit(&"animated")


## Radio rows [text, checked, action] for the ⋯ menu's "Token outline" submenu.
static func outline_menu() -> Array:
	var cur := outline_mode()
	var rows := []
	for m in TokenArt.OUTLINE_MODES:
		rows.append([OUTLINE_LABELS[m], m == cur, set_outline_mode.bind(m)])
	return rows


## Radio rows for the ⋯ menu's "Mini size" submenu (3D).
static func mini_size_menu() -> Array:
	var cur := mini_size_percent()
	var rows := []
	for p in range(MINI_SIZE_MIN, MINI_SIZE_MAX + 1, 10):
		rows.append(["%d %%" % p + ("  (default)" if p == 100 else ""), p == cur, set_mini_size_percent.bind(p)])
	return rows


# Looked up as a node: scripts run with -s compile before the autoloads exist.
static func _session() -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	return tree.root.get_node_or_null(^"Session") if tree != null else null


## 0 Tiny .. 5 Gargantuan: an explicit size wins (Medium is V1's default, so it does not count), then the footprint
## of V1's 200-400 % art, then V1's 50 % familiars as Tiny.
static func size_class(c: CreatureState) -> int:
	var i := CLASS_KEYS.find(c.size_category.strip_edges().to_lower())
	if i >= 0 and i != MEDIUM:
		return i
	var fp := c.get_footprint()
	if fp >= 2:
		return mini(fp + 1, GARGANTUAN)
	if c.token_scale <= TINY_SCALE and not c.is_player:
		return TINY
	return MEDIUM


## token_scale relative to the size class: V1's 200/300/400 % for big art and 50 % for familiars are the class
## itself, not a nudge. A PC never grows from it: V1's 140-200 % party sizes only made padded art fill a cell, which
## the trimmed art already does.
static func relative_scale(c: CreatureState) -> float:
	var cls := size_class(c)
	var rel := c.token_scale
	if cls >= LARGE and c.token_scale >= 1.5:
		rel = c.token_scale / float(cls - 1)
	elif cls == TINY and c.token_scale <= TINY_SCALE:
		rel = c.token_scale / 0.5
	return minf(rel, 1.0) if c.is_player else rel


## Size factor from a relative token_scale: down to NUDGE_MIN fully, up only gently, never past NUDGE_MAX.
static func size_nudge(rel: float) -> float:
	if rel <= 1.0:
		return clampf(rel, NUDGE_MIN, 1.0)
	return minf(1.0 + (rel - 1.0) * NUDGE_UP_GAIN, NUDGE_MAX)


## Longest side of the drawn part on the 2D table, in cells.
static func content_cells_2d(c: CreatureState) -> float:
	return CONTENT_2D[size_class(c)] * size_nudge(relative_scale(c))


## A 3D standee's figure in cells (x = width, y = height) for art of [param aspect] (width / height), times the
## "Mini size" setting (or [param mini_k] when > 0).
static func mini_box(c: CreatureState, aspect: float, mini_k: float = -1.0) -> Vector2:
	var cls := size_class(c)
	var a := maxf(aspect, 0.05)
	var k := size_nudge(relative_scale(c)) * (mini_k if mini_k > 0.0 else mini_size())
	var h := MINI_HEIGHT[cls] * k
	var w := h * a
	if w > MINI_WIDTH[cls] * k:
		w = MINI_WIDTH[cls] * k
		h = w / a
	return Vector2(w, h)


static func base_radius(c: CreatureState) -> float:
	return BASE_RADIUS[size_class(c)]


## token_scale for V1's browser client: the drawn part ([param fill] of the served image's side) gets its 2D size.
static func web_scale(c: CreatureState, fill: float) -> float:
	return snappedf(content_cells_2d(c) / (WEB_TOKEN_CELLS * clampf(fill, 0.2, 1.0)), 0.001)
