class_name HandoutsPage
extends ProgressPage

## Handouts: texts and pictures the DM prepares and shows on the players' phones and the TV, to everyone or to one
## player (decision D39).

const PREVIEW_PX := 420

## Shows a dialog (the window's one-at-a-time slot).
var show_dialog: Callable

var title_add: LineEdit
var tree: Tree
var detail: VBoxContainer
var title_edit: LineEdit
var encounter_option: OptionButton
var preview: TextureRect
var text_edit_box: TextEdit
var show_btn: HandoutShowButton
var stop_btn: Button
var status_label: Label
## Every showing, read-aloud texts and recaps of any encounter included, each with ■.
var showing_box: ShowingNowBox
var selected := ""

var _filling := false
var _preview_file := ""


func _init() -> void:
	super()
	name = "Handouts"
	var add_row := SheetUI.hbox(self, 6)
	title_add = line_edit("Title of a new handout, e.g. Letter from Edda Quill")
	add_row.add_child(title_add)
	button(add_row, "＋ Text", "A handout you write: a letter, a note, a riddle", add_text_handout, &"AccentButton")
	button(add_row, "＋ Picture…", "A picture from a file (kept here at most %d px, without its metadata)" % CampaignHandouts.MAX_PX,
		open_picture, &"AccentButton")
	var split := HSplitContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(split)
	tree = make_tree(PackedStringArray(["Handout", "For", "Showing"]))
	tree.custom_minimum_size = Vector2(380, 0)
	tree.set_column_custom_minimum_width(1, 170)
	tree.set_column_custom_minimum_width(2, 90)
	tree.size_flags_stretch_ratio = 0.8
	tree.item_selected.connect(func() -> void:
		var it := tree.get_selected()
		if it != null:
			select_handout(str(it.get_metadata(0))))
	split.add_child(tree)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.add_child(scroll)
	detail = SheetUI.vbox(scroll, 6)
	detail.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_edit = line_edit("Title")
	title_edit.max_length = CampaignHandouts.MAX_TITLE
	title_edit.text_changed.connect(func(_t: String) -> void:
		if not _filling:
			queue_save("fields", _save_fields.bind(selected)))
	detail.add_child(title_edit)
	var erow := SheetUI.hbox(detail, 6)
	erow.add_child(SheetUI.dim("For"))
	encounter_option = OptionButton.new()
	encounter_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	encounter_option.clip_text = true
	encounter_option.fit_to_longest_item = false
	encounter_option.tooltip_text = "The encounter it belongs to: the table's Story panel lists it first there"
	encounter_option.item_selected.connect(func(_i: int) -> void:
		if not _filling:
			_save_fields(selected))
	erow.add_child(encounter_option)
	preview = TextureRect.new()
	preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	preview.custom_minimum_size = Vector2(0, 220)
	detail.add_child(preview)
	text_edit_box = text_edit("The handout's text (a caption for a picture)", 140)
	text_edit_box.text_changed.connect(func() -> void:
		if not _filling:
			queue_save("fields", _save_fields.bind(selected)))
	detail.add_child(text_edit_box)
	var arow := SheetUI.hbox(detail, 6)
	show_btn = HandoutShowButton.new()
	show_btn.picked.connect(func(seats: PackedStringArray) -> void: show_to(selected, seats))
	arow.add_child(show_btn)
	stop_btn = button(arow, "■ Stop showing", "Take it off the phones and the TV", func() -> void: stop(selected))
	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	arow.add_child(sp)
	button(arow, "✕ Remove", "Delete this handout (and its picture)", func() -> void: confirm_remove(selected), &"DangerButton")
	status_label = faint(detail, "")
	showing_box = ShowingNowBox.new()
	showing_box.changed.connect(_refresh_showing)
	add_child(showing_box)


func refresh() -> void:
	tree.clear()
	var root := tree.create_item()
	var list := CampaignHandouts.list(dir)
	for h: Dictionary in list:
		var it := tree.create_item(root)
		it.set_text(0, "%s %s" % ["🖼" if h["kind"] == "image" else "📜", h["title"]])
		it.set_text(1, encounter_title(str(h["encounter"])) if str(h["encounter"]) != "" else "—")
		var st := HandoutShow.status_of(dir, str(h["id"]))
		it.set_text(2, "📨 now" if st != "" else "")
		it.set_tooltip_text(2, st)
		it.set_metadata(0, h["id"])
	if CampaignLoot.index_of(list, selected) < 0:
		selected = str(list[0]["id"]) if not list.is_empty() else ""
	select_handout(selected)


func select_handout(id: String) -> void:
	flush_pending()
	selected = id
	var h := CampaignHandouts.find(dir, id)
	detail.visible = not h.is_empty()
	if h.is_empty():
		return
	_filling = true
	title_edit.text = str(h["title"])
	encounter_option.clear()
	encounter_option.add_item("— the whole campaign")
	encounter_option.set_item_metadata(0, "")
	for e in encounters:
		encounter_option.add_item(str(e["title"]))
		encounter_option.set_item_metadata(encounter_option.item_count - 1, e["id"])
		if e["id"] == h["encounter"]:
			encounter_option.select(encounter_option.item_count - 1)
	text_edit_box.text = str(h["text"])
	_filling = false
	var file := CampaignHandouts.image_path(dir, h)
	if file != _preview_file:
		_preview_file = file
		preview.texture = _thumbnail(file) if file != "" else null
	preview.visible = file != ""
	_update_status(h)
	var root := tree.get_root()
	for it in (root.get_children() if root != null else []):
		if str(it.get_metadata(0)) == id and not it.is_selected(0):
			it.select(0)


func add_text_handout() -> Dictionary:
	var h := CampaignHandouts.add_text(dir, title_add.text.strip_edges() if title_add.text.strip_edges() != "" else "New handout", "",
		here)
	if h.is_empty():
		message.emit("Handout not added: " + CampaignHandouts.last_error, &"error")
		return h
	title_add.text = ""
	selected = str(h["id"])
	reload()
	changed.emit()
	text_edit_box.grab_focus.call_deferred()
	return h


func open_picture() -> void:
	var fd := FileDialog.new()
	fd.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	fd.access = FileDialog.ACCESS_FILESYSTEM
	fd.title = "A picture to hand out"
	fd.use_native_dialog = false
	fd.filters = PackedStringArray(["*.jpg, *.jpeg, *.png, *.webp ; Pictures"])
	fd.file_selected.connect(func(path: String) -> void: add_picture(path))
	show_dialog.call(fd, false)
	fd.popup_centered_ratio(0.7)


func add_picture(path: String) -> Dictionary:
	var h := CampaignHandouts.add_image(dir, path, title_add.text.strip_edges(), here)
	if h.is_empty():
		message.emit("Picture not added: " + CampaignHandouts.last_error, &"error")
		return h
	title_add.text = ""
	selected = str(h["id"])
	message.emit("%s added to the handouts" % h["title"], &"success")
	reload()
	changed.emit()
	return h


func show_to(id: String, seats: PackedStringArray) -> bool:
	flush_pending()
	selected = id
	var h := CampaignHandouts.find(dir, id)
	if h.is_empty():
		return false
	if not CampaignHandouts.is_showable(dir, h):
		message.emit("Write the handout's text first", &"warning")
		return false
	if HandoutShow.show(dir, h, seats).is_empty():
		message.emit("The player view is not available", &"error")
		return false
	message.emit("%s shown to %s%s" % [h["title"], HandoutShow.audience_text(seats),
		"" if HandoutShow.server_running() else " (the player view is off: 📡 Players starts it)"], &"success")
	refresh()
	return true


func stop(id: String) -> bool:
	if not HandoutShow.stop(dir, id):
		return false
	refresh()
	return true


func confirm_remove(id: String) -> void:
	var h := CampaignHandouts.find(dir, id)
	if h.is_empty():
		return
	var d := ConfirmDialog.new()
	d.title = "Remove handout"
	d.dialog_text = "Delete \"%s\"%s? It also leaves the players' phones." % [h["title"], " and its picture" if h["kind"] == "image" else ""]
	d.ok_button_text = "Remove"
	d.get_ok_button().theme_type_variation = &"DangerButton"
	d.answered.connect(func(ok: bool) -> void:
		if ok:
			remove(id))
	show_dialog.call(d)


func remove(id: String) -> bool:
	drop_pending()
	HandoutShow.stop(dir, id)
	if CampaignHandouts.remove(dir, id) != OK:
		message.emit("Not removed: " + CampaignHandouts.last_error, &"error")
		return false
	selected = ""
	reload()
	changed.emit()
	return true


func _save_fields(id: String) -> void:
	if id == "" or CampaignHandouts.find(dir, id).is_empty():
		return
	var enc := str(encounter_option.get_item_metadata(encounter_option.selected)) if encounter_option.selected >= 0 else ""
	if CampaignHandouts.update(dir, id, {"title": title_edit.text if title_edit.text.strip_edges() != "" else "Handout",
			"text": text_edit_box.text, "encounter": enc}) != OK:
		message.emit("Not saved: " + CampaignHandouts.last_error, &"error")
		return
	var h := CampaignHandouts.find(dir, id)
	if not HandoutShow.showing_of(dir, id).is_empty() and CampaignHandouts.is_showable(dir, h):
		HandoutShow.refresh(dir, h)
	var root := tree.get_root()
	for it in (root.get_children() if root != null else []):
		if str(it.get_metadata(0)) == id:
			it.set_text(0, "%s %s" % ["🖼" if h["kind"] == "image" else "📜", h["title"]])
			it.set_text(1, encounter_title(enc) if enc != "" else "—")


## The "Showing" column and the selected handout's status after a showing started, ended or changed elsewhere.
func _refresh_showing() -> void:
	var root := tree.get_root()
	for it in (root.get_children() if root != null else []):
		var st := HandoutShow.status_of(dir, str(it.get_metadata(0)))
		it.set_text(2, "📨 now" if st != "" else "")
		it.set_tooltip_text(2, st)
	var h := CampaignHandouts.find(dir, selected) if selected != "" else {}
	if not h.is_empty():
		_update_status(h)


func _update_status(h: Dictionary) -> void:
	var st := HandoutShow.status_of(dir, str(h["id"]))
	stop_btn.disabled = st == ""
	status_label.text = st if st != "" else ("Not showing. 📨 Show puts it on the phones and the TV." if HandoutShow.server_running()
		else "Not showing. The player view is off: 📡 Players starts it.")


static func _thumbnail(path: String) -> Texture2D:
	var r := MediaFiles.load_image_file(path)
	if not r["ok"]:
		return null
	var img: Image = r["image"]
	var long_side := maxi(img.get_width(), img.get_height())
	if long_side > PREVIEW_PX:
		var k := float(PREVIEW_PX) / long_side
		img.resize(maxi(1, roundi(img.get_width() * k)), maxi(1, roundi(img.get_height() * k)), Image.INTERPOLATE_BILINEAR)
	return ImageTexture.create_from_image(img)
