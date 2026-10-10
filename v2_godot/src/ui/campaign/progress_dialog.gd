class_name CampaignProgressDialog
extends AcceptDialog

## A campaign's progress window: sessions, loot, quests, NPCs, calendar and flags, handouts.

signal message(text: String, kind: StringName)
## progress.json or the handouts changed.
signal changed()

const MAX_SIZE := Vector2i(1280, 820)
const PAGES: PackedStringArray = ["sessions", "loot", "quests", "npcs", "calendar", "handouts"]

var dir := ""
var tabs: TabContainer
var sessions: SessionsPage
var loot: LootPage
var quests: QuestsPage
var npcs: NpcsPage
var calendar: CalendarPage
var handouts: HandoutsPage
var header: Label

var _child: Window = null


func _init() -> void:
	name = "CampaignProgressDialog"
	theme = ThemeBuilder.create_theme()
	title = "📒 Campaign progress"
	ok_button_text = "Close"
	exclusive = true
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	add_child(box)
	header = Label.new()
	header.theme_type_variation = &"DimLabel"
	header.clip_text = true
	header.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	header.custom_minimum_size = Vector2(200, 0)
	box.add_child(header)
	tabs = TabContainer.new()
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(tabs)
	sessions = SessionsPage.new()
	loot = LootPage.new()
	quests = QuestsPage.new()
	npcs = NpcsPage.new()
	calendar = CalendarPage.new()
	handouts = HandoutsPage.new()
	var titles := ["🗓 Sessions", "💰 Loot", "📜 Quests", "🗣 NPCs", "📅 Calendar & flags", "📨 Handouts"]
	var i := 0
	for p: ProgressPage in [sessions, loot, quests, npcs, calendar, handouts]:
		tabs.add_child(p)
		tabs.set_tab_title(i, titles[i])
		p.message.connect(func(text: String, kind: StringName) -> void: message.emit(text, kind))
		p.changed.connect(_on_page_changed.bind(p))
		i += 1
	sessions.show_dialog = show_child
	handouts.show_dialog = show_child
	tabs.tab_changed.connect(func(t: int) -> void:
		_flush_all()
		var shown := tabs.get_child(t) as ProgressPage
		if shown != null and dir != "":
			shown.reload())
	visibility_changed.connect(func() -> void:
		if not visible:
			_flush_all()
			queue_free())


func _ready() -> void:
	var view := get_tree().root.get_visible_rect().size
	min_size = Vector2i(mini(MAX_SIZE.x, int(view.x) - 40), mini(MAX_SIZE.y, int(view.y) - 60))


## Opens on [param page_id] (PAGES) for the campaign at [param p_dir]; [param here]: the encounter open at the table.
func open_for(p_dir: String, page_id: String = "sessions", here: String = "") -> void:
	dir = p_dir
	var scan := CampaignScanner.scan(dir)
	var encs: Array[Dictionary] = []
	for e in CampaignScanner.encounters(scan):
		encs.append({"id": e["id"], "title": e["title"]})
	title = "📒 %s — progress" % scan["title"]
	var why := CampaignStore.writable_error()
	header.text = ("⚠ " + why) if why != "" else "🔒 Private: kept in campaigns/%s (git-ignored); sessions/ holds a Markdown file per session." % dir.get_file()
	header.tooltip_text = dir
	for p: ProgressPage in [sessions, loot, quests, npcs, calendar, handouts]:
		p.open(dir, encs, here)
	show_page(page_id)


func show_page(page_id: String) -> void:
	var i := PAGES.find(page_id)
	if i >= 0:
		tabs.current_tab = i


func get_page(id: String) -> ProgressPage:
	var i := PAGES.find(id)
	return tabs.get_child(i) as ProgressPage if i >= 0 else null


## A dialog over this one (one at a time).
func show_child(d: Window, centered: bool = true) -> void:
	if _child != null and is_instance_valid(_child) and _child != d:
		_child.queue_free()
	if d.get_parent() == null:
		add_child(d)
	_child = d
	if centered:
		d.popup_centered()


func current_child() -> Window:
	return _child if _child != null and is_instance_valid(_child) and _child.visible else null


func _flush_all() -> void:
	for p: ProgressPage in [sessions, loot, quests, npcs, calendar, handouts]:
		if p != null:
			p.flush_pending()


## The other pages re-read the file when they are shown (tab_changed).
func _on_page_changed(_from: ProgressPage) -> void:
	changed.emit()
