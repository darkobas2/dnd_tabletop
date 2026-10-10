class_name PlayersRequestsTab
extends VBoxContainer

## The Players window's Requests tab: what waits for the DM (sheet requests, casts, level-ups — Review… opens the wizard —,
## phones asking for a character, photos), open roll requests, the phones' changes with Undo, and messages (rolls for the
## DM, answers, whispers with Reply).

## After every refresh: what waits for the DM plus the messages not seen yet.
signal counted(count: int)

## The newest changes shown at first ("Show all" lists every seat's last PlayerDesk.RING).
const SHOWN_CHANGES := 12

var list: VBoxContainer
var status: Label
var reply_box: HBoxContainer
var reply_edit: LineEdit
var reply_label: Label
var _count := 0
var _queued := false
var _reply_seat := ""
var _all_changes := false


func _init() -> void:
	name = "Requests"
	add_theme_constant_override("separation", 8)


func _ready() -> void:
	var hint := PlayerViewPopup.dim_label("What the phones ask of you, the changes they made (undo them here), and messages. Every roll is in the combat log too.")
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.custom_minimum_size = Vector2(600, 0)
	add_child(hint)
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 8)
	add_child(top)
	var ask := Button.new()
	ask.text = "🎲 Ask for a roll…"
	ask.tooltip_text = "A check or saving throw the players roll on their phones (blind if you like)"
	ask.focus_mode = Control.FOCUS_NONE
	ask.pressed.connect(open_roll_request)
	top.add_child(ask)
	var clear := Button.new()
	clear.text = "Clear messages"
	clear.focus_mode = Control.FOCUS_NONE
	clear.pressed.connect(func() -> void:
		PlayerView.requests.clear_messages()
		refresh())
	top.add_child(clear)
	status = PlayerViewPopup.dim_label("")
	status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	status.clip_text = true
	top.add_child(status)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.custom_minimum_size = Vector2(0, 240)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)
	list = VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 4)
	scroll.add_child(list)
	reply_box = HBoxContainer.new()
	reply_box.add_theme_constant_override("separation", 8)
	reply_box.visible = false
	add_child(reply_box)
	reply_label = PlayerViewPopup.dim_label("")
	reply_box.add_child(reply_label)
	reply_edit = LineEdit.new()
	reply_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	reply_edit.max_length = PlayerDesk.MAX_WHISPER
	reply_edit.placeholder_text = "Only this player's phone sees it"
	reply_edit.add_theme_stylebox_override("normal", PlayerViewPopup.inset_box())
	reply_edit.text_submitted.connect(func(_t: String) -> void: send_reply())
	reply_box.add_child(reply_edit)
	var send := Button.new()
	send.text = "Send"
	send.focus_mode = Control.FOCUS_NONE
	send.pressed.connect(send_reply)
	reply_box.add_child(send)
	PlayerView.dm_message.connect(_on_change)
	PlayerView.requests_changed.connect(_on_change)
	visibility_changed.connect(_on_change)
	refresh.call_deferred()   # the window's tab bar learns of this tab only after its _ready


func _exit_tree() -> void:
	if PlayerView.dm_message.is_connected(_on_change):
		PlayerView.dm_message.disconnect(_on_change)
	if PlayerView.requests_changed.is_connected(_on_change):
		PlayerView.requests_changed.disconnect(_on_change)


## What waits for the DM plus the messages not seen yet.
func count() -> int:
	return _count


func refresh() -> void:
	_queued = false
	if list == null:
		return
	SheetUI.clear(list)
	var done := func(text: String, ok: bool) -> void: _said(text, ok)
	var waiting: Array[Dictionary] = PlayerView.requests.waiting()
	var rolls: Array[Dictionary] = PlayerView.requests.roll_requests()
	var changes: Array[Dictionary] = PlayerView.requests.changes()
	var messages: Array[Dictionary] = PlayerView.requests.messages()
	if not waiting.is_empty():
		_section("Waiting for you (%d)" % waiting.size())
		for w in waiting:
			list.add_child(RequestRows.waiting_row(w, done, false, _close_window, {"review": open_level_up}))
	if not rolls.is_empty():
		_section("Roll requests")
		for q in rolls:
			list.add_child(RequestRows.roll_row(q, done))
	if not changes.is_empty():
		_section("Changes from phones")
		var shown := changes.size() if _all_changes else mini(changes.size(), SHOWN_CHANGES)
		for i in shown:
			list.add_child(RequestRows.change_row(changes[i], done))
		if shown < changes.size():
			var more := Button.new()
			more.text = "Show all %d changes" % changes.size()
			more.focus_mode = Control.FOCUS_NONE
			more.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
			more.pressed.connect(func() -> void:
				_all_changes = true
				refresh())
			list.add_child(more)
	if not messages.is_empty():
		_section("Messages")
		for i in range(messages.size() - 1, -1, -1):
			list.add_child(RequestRows.message_row(messages[i], open_reply))
	if list.get_child_count() == 0:
		list.add_child(PlayerViewPopup.dim_label("Nothing yet."))
	if is_visible_in_tree():
		PlayerView.requests.mark_read()
	_count = waiting.size() + PlayerView.requests.unread_count()
	counted.emit(_count)


## The roll-request dialog over this window.
func open_roll_request(preselect: PackedStringArray = PackedStringArray()) -> RollRequestDialog:
	var d := RollRequestDialog.new()
	add_child(d)
	d.setup(preselect)
	d.asked.connect(func(text: String) -> void: _said(text, true))
	d.popup_centered()
	return d


## A phone's level-up in the level-up wizard over this window (its Review step; taking the level approves it).
func open_level_up(id: String) -> LevelUpDialog:
	var d := PlayerView.requests.open_level_up(id)
	if d == null:
		_said("Cannot open the level-up: %s" % PlayerView.requests.last_error, false)
		return null
	add_child(d)
	d.leveled.connect(func(text: String) -> void: _said(text, true))
	d.popup_centered()
	return d


## The reply line for [param seat_id]'s whisper.
func open_reply(seat_id: String, who: String) -> void:
	_reply_seat = seat_id
	reply_label.text = "To %s:" % who
	reply_box.visible = true
	reply_edit.grab_focus()


func send_reply() -> bool:
	var ok: bool = PlayerView.requests.whisper(_reply_seat, reply_edit.text)
	if ok:
		_said("Sent: %s" % reply_edit.text.strip_edges(), true)
		reply_edit.text = ""
		reply_box.visible = false
	return ok


func _section(title: String) -> void:
	var l := Label.new()
	l.text = title
	l.add_theme_color_override("font_color", PlayerViewPopup.COLOR_GOLD)
	l.add_theme_font_size_override("font_size", 13)
	list.add_child(l)


func _said(text: String, ok: bool) -> void:
	status.text = text
	status.add_theme_color_override("font_color", PlayerViewPopup.COLOR_DIM if ok else PlayerViewPopup.COLOR_ERROR)
	_on_change()


## A photo's card is a window of its own: the Players window closes first.
func _close_window() -> void:
	var w := get_window()
	if w != null and w != get_tree().root:
		w.hide()
		w.queue_free()


func _on_change(_entry: Dictionary = {}) -> void:
	if not _queued:
		_queued = true
		refresh.call_deferred()
