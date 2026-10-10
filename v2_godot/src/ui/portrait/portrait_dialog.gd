class_name PortraitDialog
extends AcceptDialog

## An AI token for an existing character (the Characters tab, a token menu): the PortraitPanel, then "Save the token"
## writes player_sprites/pc_<slug>_<id4>.png and the portrait and points the character at them through CharacterSync.edit
## (its creature on an open table follows; the old sprite stays an earlier one). "Delete the AI token…" undoes it.

signal saved(text: String)
signal message(text: String, kind: StringName)

const MAX_SIZE := Vector2i(1180, 780)

var sync: CharacterSync = null
var character_id := ""
var record: Dictionary = {}
var panel: PortraitPanel
var delete_button: Button
var delete_dialog: PortraitDeleteDialog = null
var info_label: Label
var last_error := ""


func _init() -> void:
	name = "PortraitDialog"
	title = "🎨 AI token from a photo"
	theme = ThemeBuilder.create_theme()
	exclusive = true
	dialog_hide_on_ok = false
	ok_button_text = "Save the token"
	get_ok_button().theme_type_variation = &"PrimaryButton"
	add_cancel_button("Close")
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	add_child(box)
	var top := SheetUI.hbox(box, 10)
	info_label = Label.new()
	info_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	top.add_child(info_label)
	delete_button = Button.new()
	delete_button.text = "Delete the AI token…"
	delete_button.theme_type_variation = &"DangerButton"
	delete_button.focus_mode = Control.FOCUS_NONE
	delete_button.pressed.connect(func() -> void: confirm_delete())
	top.add_child(delete_button)
	panel = PortraitPanel.new()
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	panel.message.connect(func(t: String, k: StringName) -> void: message.emit(t, k))
	panel.token_chosen.connect(func(_on: bool) -> void: _refresh())
	panel.consent_withdrawn.connect(_on_consent_withdrawn)
	box.add_child(panel)
	confirmed.connect(func() -> void: save())
	visibility_changed.connect(func() -> void:
		if not visible:
			queue_free())


func _ready() -> void:
	var view := get_tree().root.get_visible_rect().size
	min_size = Vector2i(mini(MAX_SIZE.x, int(view.x) - 40), mini(MAX_SIZE.y, int(view.y) - 60))
	max_size = Vector2i(int(view.x) - 20, int(view.y) - 40)


## False when the character cannot be read or was written by a newer version (last_error).
func open_for(id: String, p_sync: CharacterSync) -> bool:
	character_id = id
	sync = p_sync if p_sync != null else CharacterSync.new()
	record = sync.live_record(id)
	if record.is_empty():
		last_error = sync.last_error
		return false
	if sync.is_read_only(id):
		last_error = "the character was saved by a newer version of the app"
		return false
	var why := PortraitFiles.problem()
	if why != "":
		last_error = why
		return false
	var db := RulesDB.load_ruleset(Coerce.to_str(record.get("ruleset"), RulesDB.DEFAULT_RULESET))
	var portrait: Dictionary = record.get("portrait", {}) if record.get("portrait") is Dictionary else {}
	panel.setup(choices_of(record, db), portrait.get("consent", {}) if portrait.get("consent") is Dictionary else {})
	_refresh()
	return true


## The prompt's character (and its player, whose consent counts) from a record.
static func choices_of(rec: Dictionary, db: RulesDB) -> Dictionary:
	var model := CharacterModel.new(rec, db)
	var sp: Dictionary = rec.get("species", {}) if rec.get("species") is Dictionary else {}
	var sid := Coerce.to_str(sp.get("id"), "")
	var lin := db.lineage(sid, Coerce.to_str(sp.get("lineage"), ""))
	var cid := model.primary_class()
	return {"species": sid, "species_name": str(db.species_record(sid).get("name", CharacterRecord.display_name(sid))),
		"lineage_name": str(lin.get("name", "")), "class": cid, "class_name": CharacterRecord.class_label(cid, db) if cid != "" else "",
		"player": Coerce.to_str(rec.get("player"), "")}


## Writes the chosen token and portrait, then the record (one log line at a table); a failed write takes the new files
## back. An earlier AI token is deleted once the new one is in place.
func save() -> Error:
	var token := panel.token_image()
	if token == null:
		message.emit("Generate a token and press \"Use this token\" first.", &"warning")
		return ERR_UNCONFIGURED
	var s := get_node_or_null(^"/root/Session")
	var r := PortraitFiles.save_token(sync, character_id, token, panel.portrait_image(), panel.portrait_meta,
		str(s.get("adventure_dir")) if s != null else "")
	if not r["ok"]:
		return _fail(str(r["error"]), int(r["code"]))
	if str(r["warning"]) != "":
		message.emit(str(r["warning"]), &"warning")
	panel.finish_accept()
	saved.emit(str(r["line"]))
	hide()
	return OK


## Withdrawal after accept: the character shows [param replacement] (a player_sprites file; [param copy]: its own pc_ copy
## of it), else its earlier sprite (PortraitFiles.without_token); the AI token and portrait go once the record is written.
func delete_token(replacement: String = "", copy: bool = false) -> Error:
	var records := CharacterStore.list()
	var live := sync.live_record(character_id)
	var ai := PortraitFiles.ai_token_file(live)
	var shown := replacement
	var copy_path := ""
	if copy and replacement != "":
		var art := MediaFiles.load_image_file(PortraitFiles.sprites_dir().path_join(replacement))
		shown = PortraitFiles.token_file_name(character_id, _name(), PortraitFiles.used_names(records))
		copy_path = PortraitFiles.write_token(shown, art["image"]) if art["ok"] else ""
		if copy_path == "":
			return _fail("Not deleted: the copy of %s was not written (%s)" % [replacement,
				PortraitFiles.last_error if art["ok"] else art["error"]], ERR_FILE_CANT_WRITE)
	var plan := PortraitFiles.without_token(live, shown, records)
	if not plan["ok"]:
		PortraitFiles.remove_files(PackedStringArray([copy_path]))
		return _fail("Not deleted: %s" % plan["error"], ERR_INVALID_PARAMETER)
	var done := {}
	var err := sync.edit(character_id, func(r: Dictionary) -> Dictionary:
		done.merge(PortraitFiles.without_token(r, shown, records), true)
		return done["record"], "%s's AI token is deleted" % _name(), "edit")
	if err != OK or not done.get("ok", false):
		PortraitFiles.remove_files(PackedStringArray([copy_path]))
		return _fail("Not deleted: %s" % (sync.last_error if err != OK else String(done.get("error", ""))), err if err != OK else FAILED)
	var removed := PortraitFiles.remove_files(done["remove"])
	var now := Coerce.to_str((done["record"] as Dictionary).get("sprite"), "")
	_rekey_party_row(ai, now)
	record = sync.live_record(character_id)
	saved.emit("%s's AI token is deleted (%d file%s); the token is now %s" % [_name(), removed.size(), "" if removed.size() == 1 else "s", now])
	hide()
	return OK


## The confirmation, with a pick from player_sprites when the character has no earlier token to go back to.
func confirm_delete(after_withdrawal: bool = false) -> PortraitDeleteDialog:
	if delete_dialog != null and is_instance_valid(delete_dialog):
		delete_dialog.queue_free()
	delete_dialog = PortraitDeleteDialog.new()
	delete_dialog.setup(sync.live_record(character_id), CharacterStore.list(), after_withdrawal)
	delete_dialog.chosen.connect(func(sprite: String, copy: bool) -> void: delete_token(sprite, copy))
	add_child(delete_dialog)
	delete_dialog.popup_centered()
	return delete_dialog


## The player withdrew: the consent stored with the AI token no longer counts, and the token made from the photo is
## offered for deletion (the consent screen promises a library token instead).
func _on_consent_withdrawn() -> void:
	var live := sync.live_record(character_id)
	var p: Dictionary = live.get("portrait", {}) if live.get("portrait") is Dictionary else {}
	if PortraitConsent.is_valid(p.get("consent")):
		var err := sync.edit(character_id, func(r: Dictionary) -> Dictionary:
			if r.get("portrait") is Dictionary and r["portrait"].get("consent") is Dictionary:
				r["portrait"]["consent"] = PortraitConsent.withdrawn(r["portrait"]["consent"])
			return r, "", "edit", true)
		if err != OK:
			message.emit("The withdrawal is not in the character file: %s" % sync.last_error, &"error")
	record = sync.live_record(character_id)
	_refresh()
	if PortraitFiles.ai_token_file(record) != "" and is_inside_tree():
		confirm_delete(true)


## At a table the launcher is not running: the adventure's party row follows the sprite now (V1 drops a row whose file
## is gone). The launcher moves its rows itself when it reads the characters.
func _rekey_party_row(old_file: String, new_file: String) -> void:
	if sync.encounter == null:
		return
	var s := get_node_or_null(^"/root/Session")
	var dir := str(s.get("adventure_dir")) if s != null else ""
	if PortraitFiles.rekey_party_row(dir, old_file, new_file) != OK:
		message.emit("The party row stays on %s: %s" % [old_file, ConfigManager.last_error], &"warning")


func _fail(text: String, code: Error) -> Error:
	last_error = text
	message.emit(text, &"error")
	return code


func _name() -> String:
	var n := Coerce.to_str(record.get("name"), "").strip_edges()
	return n if n != "" else character_id


func _refresh() -> void:
	var ai := PortraitFiles.ai_token_file(record)
	var sprite := Coerce.to_str(record.get("sprite"), "")
	delete_button.visible = ai != ""
	info_label.text = "%s · now: %s%s" % [_name(), sprite if sprite != "" else "no sprite", " (AI token)" if ai != "" and ai == sprite else ""]
	get_ok_button().disabled = not panel.chosen
