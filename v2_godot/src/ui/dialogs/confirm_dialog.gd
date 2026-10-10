class_name ConfirmDialog
extends ConfirmationDialog

## Themed yes/no question; frees itself when closed.
## ConfirmDialog.ask(parent, "Clear walls", "Remove every wall?", func(): ..., "Clear", true)

signal answered(ok: bool)

var _on_ok: Callable
var _answered: bool = false


static func ask(parent: Node, p_title: String, text: String, on_ok: Callable, ok_text: String = "OK",
		danger: bool = false) -> ConfirmDialog:
	var d := ConfirmDialog.new()
	d.title = p_title
	d.dialog_text = text
	d.ok_button_text = ok_text
	d._on_ok = on_ok
	if danger:
		d.get_ok_button().theme_type_variation = &"DangerButton"
	parent.add_child(d)
	d.popup_centered()
	return d


func _init() -> void:
	name = "ConfirmDialog"
	theme = ThemeBuilder.create_theme()
	exclusive = true
	dialog_autowrap = true
	min_size = Vector2i(360, 0)
	get_label().custom_minimum_size = Vector2(320, 0)
	confirmed.connect(_on_confirmed)
	canceled.connect(_on_canceled)
	visibility_changed.connect(_on_visibility_changed)


func _on_confirmed() -> void:
	_answered = true
	answered.emit(true)
	if _on_ok.is_valid():
		_on_ok.call()


func _on_canceled() -> void:
	if not _answered:
		_answered = true
		answered.emit(false)


## AcceptDialog hides before it emits confirmed, so the "no answer" case is decided one frame later.
func _on_visibility_changed() -> void:
	if not visible:
		_finish.call_deferred()


func _finish() -> void:
	_on_canceled()
	queue_free()
