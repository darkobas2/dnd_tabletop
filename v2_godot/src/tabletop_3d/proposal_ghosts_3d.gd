class_name ProposalGhosts3D
extends Node3D

## The phones' aimed areas waiting for the DM on the 3D table: dashed templates named after caster and spell (D28).

var items: Array[AreaEffect3D] = []

var _pv: Node = null


func _init() -> void:
	name = "ProposalGhosts"


func _ready() -> void:
	_pv = get_node_or_null(^"/root/PlayerView")
	if _pv != null:
		_pv.connect("requests_changed", refresh)
	refresh()


func _exit_tree() -> void:
	if _pv != null and _pv.is_connected("requests_changed", refresh):
		_pv.disconnect("requests_changed", refresh)


func refresh() -> void:
	for it in items:
		it.queue_free()
	items.clear()
	var reqs: Object = _pv.get("requests") if _pv != null else null
	if reqs == null:
		return
	for g: Dictionary in reqs.call("ghosts"):
		var e := (g["effect"] as MapEffect).duplicate_effect()
		e.animation = ""
		e.name = "📱 " + str(g["label"])
		var item := AreaEffect3D.new()
		item.is_ghost = true
		add_child(item)
		item.setup(e)
		items.append(item)
