class_name AnimateMapDialog
extends AcceptDialog
## The "Animate map" dialog: a "Living map (free)" tab and a "Veo AI video (paid)" tab. Create it once and keep it:
## closing it while a generation runs only hides it, and even a freed dialog leaves the job resumable for 2 days.

signal map_generated(new_map_path: String)
signal map_imported(new_map_path: String)
signal living_settings_saved(map_path: String, overrides: Dictionary)

const TAB_LIVING := 0
const TAB_VEO := 1
## An embedded window on a 1600x900 canvas cannot be taller than about 760 units.
const DEFAULT_SIZE := Vector2i(1060, 760)

var use_own_theme := true
## Tests and tools: the API base URL and the project root holding the adventure config (default res://..).
var veo_base_url := "":
	set(v):
		veo_base_url = v
		if pipeline and v != "":
			pipeline.get_client().base_url = v
var project_root := "":
	set(v):
		project_root = v
		if pipeline:
			pipeline.project_root = v
		if living_tab:
			living_tab.project_root = v

var pipeline: VeoPipeline
var living_tab: AnimateLivingTab
var veo_tab: AnimateVeoTab
var _tabs: TabContainer
var _map_path := ""


func _init() -> void:
	title = "Animate map"
	ok_button_text = "Close"
	size = DEFAULT_SIZE
	min_size = Vector2i(900, 600)
	wrap_controls = false   # keep the chosen size; both tabs scroll or stretch inside it
	transient = true
	exclusive = true
	pipeline = VeoPipeline.new()
	pipeline.name = "VeoPipeline"
	add_child(pipeline)
	_tabs = TabContainer.new()
	_tabs.name = "Tabs"
	add_child(_tabs)
	living_tab = AnimateLivingTab.new()
	living_tab.name = "Living"
	_tabs.add_child(living_tab)
	_tabs.set_tab_title(TAB_LIVING, "Living map (free)")
	veo_tab = AnimateVeoTab.new()
	veo_tab.name = "Veo"
	veo_tab.pipeline = pipeline
	_tabs.add_child(veo_tab)
	_tabs.set_tab_title(TAB_VEO, "Veo AI video (paid)")
	living_tab.settings_saved.connect(func(o: Dictionary) -> void: living_settings_saved.emit(_map_path, o))
	living_tab.preview.analyzed.connect(func(_c: Dictionary, _a: Dictionary) -> void:
		veo_tab.set_map_size(living_tab.preview.get_native_size()))   # before set_analysis: the grid first
	living_tab.preview.analyzed.connect(veo_tab.set_analysis)
	veo_tab.map_imported.connect(func(p: String) -> void: map_imported.emit(p))
	veo_tab.open_requested.connect(_on_open_requested)
	visibility_changed.connect(_on_visibility_changed)


func _ready() -> void:
	if use_own_theme and theme == null:
		theme = MediaUiTheme.build()
	if veo_base_url != "":
		pipeline.get_client().base_url = veo_base_url


## cols/rows 0 = resolve the grid like the launcher (adventure entry, "<c>x<r>" in the name, else 20 columns);
## category_dir "" = the map's folder. Call it while the dialog is inside the tree.
func open_for_map(map_path: String, cols: int = 0, rows: int = 0, category_dir: String = "") -> void:
	_map_path = MediaFiles.normalize_path(map_path)
	var media := MediaService.get_instance()
	var is_video := media.is_video_file(_map_path) if media else false
	var poster := media.get_poster_path(_map_path) if media and is_video else ""
	title = "Animate map: %s" % _map_path.get_file()
	living_tab.project_root = project_root
	pipeline.project_root = project_root
	var grid := Vector2i(cols, rows)
	if grid.x <= 0:
		var r := AdventureConfigPatch.resolve_grid(AdventureConfigPatch.adventure_dir_for(_map_path, project_root), _map_path.get_file())
		grid = Vector2i(r.x, r.y if grid.y <= 0 else grid.y)
	living_tab.setup(_map_path, grid.x, is_video, poster)
	veo_tab.setup(_map_path, grid.x, grid.y, MediaFiles.normalize_path(category_dir) if category_dir != "" else "", is_video)
	if not visible:
		popup_centered_clamped(DEFAULT_SIZE, 0.94)


## Rows stay 0 until the map is decoded when open_for_map got 0.
func get_grid() -> Vector2i:
	return veo_tab.get_grid()


func show_tab(which: StringName) -> void:
	_tabs.current_tab = TAB_VEO if which == &"veo" else TAB_LIVING


func get_current_tab() -> StringName:
	return &"veo" if _tabs.current_tab == TAB_VEO else &"living"


func get_map_path() -> String:
	return _map_path


func is_busy() -> bool:
	return pipeline.is_busy()


## Hidden: release the preview and pause the result video; open_for_map() sets both up again.
func _on_visibility_changed() -> void:
	veo_tab.result_panel.set_active(visible)
	if not visible:
		living_tab.preview.release()


func _on_open_requested(path: String) -> void:
	hide()
	map_generated.emit(path)
