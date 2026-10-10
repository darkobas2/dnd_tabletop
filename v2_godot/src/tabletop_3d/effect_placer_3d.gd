class_name EffectPlacer3D
extends Node3D

## Places a catalog effect: the preview follows the pointer with the 2D snapping rules, cones
## and lines take a second click to aim (15° steps, Shift = free), the wheel resizes.

signal placed(effect: MapEffect)
signal cancelled()
## The preview moved or resized (the controller highlights the creatures inside it).
signal changed()

const AIM_STEP_DEG := 15.0

var active := false
var aiming := false
var effect: MapEffect = null
var preview: AreaEffect3D = null


func _init() -> void:
	name = "EffectPlacer"


## Starts placing [param effect_name] with its center at [param center_cells]. With
## [param origin_fixed] (the map menu's cell) circles and cubes are placed at once and cones and
## lines only need aiming. Returns false for an unknown effect.
func begin(effect_name: String, center_cells: Vector2, origin_fixed: bool) -> bool:
	var data: Dictionary = AreaEffectsCatalog.CATALOG.get(effect_name, {})
	if data.is_empty():
		cancel(true)
		return false
	var shape := str(data.get("shape", "circle"))
	var radius := int(data.get("radius", 4))
	return begin_effect(MapEffect.create(effect_name, shape, MapEffect.snapped_center(shape, radius, center_cells), radius,
		str(data.get("color", "#ff4500")), float(data.get("opacity", 0.35)), str(data.get("animation", ""))), origin_fixed)


## Starts placing a built effect (a cast spell's area) where it is; [param origin_fixed] as in begin(): a cone or line
## from its caster only aims.
func begin_effect(e: MapEffect, origin_fixed: bool) -> bool:
	cancel(true)
	effect = e
	active = true
	aiming = false
	preview = AreaEffect3D.new()
	add_child(preview)
	preview.setup(effect)
	preview.set_preview(true)
	if origin_fixed:
		if needs_aim():
			aiming = true
		else:
			_finish()
			return true
	changed.emit()
	return true


func needs_aim() -> bool:
	return effect != null and effect.shape in ["cone", "line"]


## The pointer is over [param cells] (continuous cell coordinates).
func update_pointer(cells: Vector2, free_aim: bool) -> void:
	if not active:
		return
	if aiming:
		var d := cells - effect.get_center()
		if d.length() < 0.05:
			return
		var deg := rad_to_deg(d.angle())
		if not free_aim:
			deg = roundf(deg / AIM_STEP_DEG) * AIM_STEP_DEG
		effect.rotation = fposmod(deg, 360.0)
	else:
		effect.set_center(MapEffect.snapped_center(effect.shape, effect.radius, cells))
	preview.refresh()
	changed.emit()


## A click: fixes the origin of a cone/line (then aim), otherwise places the effect.
func click() -> void:
	if not active:
		return
	if needs_aim() and not aiming:
		aiming = true
		return
	_finish()


func wheel(step: int) -> void:
	if not active:
		return
	effect.radius = maxi(1, effect.radius + step)
	if not aiming: # an aimed origin (a caster) stays where it is
		effect.set_center(MapEffect.snapped_center(effect.shape, effect.radius, effect.get_center()))
	preview.refresh()
	changed.emit()


func cancel(silent: bool = false) -> void:
	if not active:
		return
	_clear()
	if not silent:
		cancelled.emit()


func _finish() -> void:
	var e := effect
	_clear()
	placed.emit(e)


func _clear() -> void:
	active = false
	aiming = false
	effect = null
	if preview != null:
		preview.queue_free()
		preview = null
