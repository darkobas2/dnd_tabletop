class_name ShowingNowBox
extends VBoxContainer

## "📨 Showing now": everything on the phones and the TV, of any encounter or campaign, each with its audience and ■.

## The showings changed (shown, stopped, edited): the host updates its own buttons.
signal changed()

const MAX_ROWS := 6

var head: Label
var stop_all_btn: Button
var rows: VBoxContainer

var _source: Object = null
var _queued := false


func _init() -> void:
	name = "ShowingNow"
	visible = false
	add_theme_constant_override("separation", 2)
	var top := SheetUI.hbox(self, 6)
	head = Label.new()
	head.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_theme_color_override("font_color", ThemeBuilder.GOLD_HOVER)
	top.add_child(head)
	stop_all_btn = ProgressPage.button(top, "■ Stop all", "Take every handout and text off the phones and the TV", stop_all)
	rows = SheetUI.vbox(self, 2)


func _enter_tree() -> void:
	var pv := HandoutShow.player_view()
	_source = pv.get("handouts") if pv != null else null
	if _source != null and not _source.is_connected("changed", _queue_refresh):
		_source.connect("changed", _queue_refresh)
	refresh()


func _exit_tree() -> void:
	if _source != null and _source.is_connected("changed", _queue_refresh):
		_source.disconnect("changed", _queue_refresh)
	_source = null


func refresh() -> void:
	_queued = false
	var list := HandoutShow.showings()
	visible = not list.is_empty()
	SheetUI.clear(rows)
	head.text = "📨 Showing now (%d)" % list.size()
	for s: Dictionary in list.slice(0, MAX_ROWS):
		var row := SheetUI.hbox(rows, 6)
		var who := HandoutShow.audience_text(s["seats"])
		var l := Label.new()
		l.text = "%s %s · %s" % [HandoutShow.icon_of(s), s["title"], who]
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.clip_text = true
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		l.mouse_filter = Control.MOUSE_FILTER_PASS
		l.tooltip_text = "%s\nShowing to %s" % [s["title"], who]
		row.add_child(l)
		var hid := str(s["hid"])
		ProgressPage.button(row, "■", "Stop showing \"%s\"" % s["title"], func() -> void: stop(hid))
	if list.size() > MAX_ROWS:
		ProgressPage.faint(rows, "… and %d more" % (list.size() - MAX_ROWS))


func stop(hid: String) -> bool:
	var pv := HandoutShow.player_view()
	return pv != null and bool(pv.get("handouts").stop(hid))


func stop_all() -> void:
	var pv := HandoutShow.player_view()
	if pv != null:
		pv.get("handouts").stop_all()


# Deferred: a click on ■ must not free its own button mid-signal, and several changes make one refresh.
func _queue_refresh() -> void:
	if not _queued:
		_queued = true
		_refresh_queued.call_deferred()


func _refresh_queued() -> void:
	if _queued and is_inside_tree():
		refresh()
		changed.emit()
