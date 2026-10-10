class_name TokenHpBar
extends Node2D

## HP bar under a token (own node so a player-facing window can hide it). Its height is a constant
## screen size; the width follows the footprint. Unshaded, so fog darkness never hides it.

const BAR_H_PX := 5.0

var token: TokenItem


func _init(p_token: TokenItem) -> void:
	token = p_token
	name = "HpBar"
	var mat := CanvasItemMaterial.new()
	mat.light_mode = CanvasItemMaterial.LIGHT_MODE_UNSHADED
	material = mat


func _draw() -> void:
	var c := token.creature
	var s := token.view_scale
	var bar_w := token.base_size_px * 0.90
	var bar_h := BAR_H_PX * s
	var bar_y := token.base_size_px * 0.5 + 3.0 * s
	var bar_x := -bar_w * 0.5
	var alpha := 1.0 if c.is_visible else 0.7
	draw_rect(Rect2(bar_x - s, bar_y - s, bar_w + 2.0 * s, bar_h + 2.0 * s), Color(0, 0, 0, 0.85 * alpha), true)
	draw_rect(Rect2(bar_x, bar_y, bar_w, bar_h), Color(0.10, 0.12, 0.16, alpha), true)
	var ratio := clampf(float(c.hp) / maxf(float(c.hp_max), 1.0), 0.0, 1.0)
	var fill := Color("#22c55e")
	if c.is_dead():
		fill = Color("#4b5563")
	elif ratio <= 0.25:
		fill = Color("#ef4444")
	elif ratio <= 0.5:
		fill = Color("#f59e0b")
	if ratio > 0.0:
		draw_rect(Rect2(bar_x, bar_y, bar_w * ratio, bar_h), Color(fill, alpha), true)
	if c.hp_temp > 0:
		var temp_w := bar_w * clampf(float(c.hp_temp) / maxf(float(c.hp_max), 1.0), 0.05, 1.0)
		draw_rect(Rect2(bar_x, bar_y - 3.0 * s, temp_w, 2.0 * s), Color("#60a5fa", alpha), true)
	for tick: float in [0.25, 0.5, 0.75]:
		var tx := bar_x + bar_w * tick
		draw_line(Vector2(tx, bar_y), Vector2(tx, bar_y + bar_h), Color(0.05, 0.05, 0.08, 0.55 * alpha), s)
