extends RefCounted

## Builds a small V1-shaped asset tree under the test sandbox for the launcher tests: the frozen
## adventure/Forest fixtures plus generated token PNGs, a fake video map with a poster, a GIF
## named .jpg and an .ogv. Nothing outside user://test_sandbox is touched.

const TOKENS := {
	"monster_tokens": ["Beholder.png", "Giant_Rat.png", "Mind_Flayer.png", "Cultist.png", "Goblin.png", "Ancient_Red_Dragon.png"],
	"player_sprites": ["Artificer.png", "Aasimar_Cleric.png", "Elf_Cleric.png", "Elf_Cleric2.png", "Elf_Cleric3.png", "Human_Fighter.png", "Half_Elf_Bard.png"],
	"summon_tokens": ["Owl_Familiar.png", "Wolf.png"],
}
## GIF89a header + a 1x1 logical screen and trailer: enough for content sniffing.
const GIF_BYTES: PackedByteArray = [0x47, 0x49, 0x46, 0x38, 0x39, 0x61, 0x1B, 0x03, 0x2B, 0x02, 0x00, 0x00, 0x00, 0x3B]


## Returns the base dir. [param t] is the test script (assertions.gd helpers).
static func build(t, name: String, extra_maps: bool = true) -> String:
	var base: String = t.sandbox_abs(name)
	var lib := base.path_join("map_library")
	var jpg: String = t.fixture_file("map_library/Forest/Witchs Herbgarden - 32x22.jpg")
	t.copy_file(jpg, lib.path_join("Forest/Witchs Herbgarden - 32x22.jpg"))
	t.copy_file(t.fixture_file("map_library/Forest/config.json"), lib.path_join("Forest/config.json"))
	t.copy_file(t.fixture_file("map_library/config.json"), lib.path_join("config.json"))
	if extra_maps:
		t.copy_file(jpg, lib.path_join("Forest/Mana Tree.jpg"))
		t.copy_file(jpg, lib.path_join("Cave/Deep Lake - 10x8.jpg"))
		t.copy_file(jpg, lib.path_join("Cave/Clip.poster.jpg"))
		write_bytes(lib.path_join("Cave/Clip.mp4"), fake_mp4())
		write_bytes(lib.path_join("Coast/Ship Graveyard.jpg"), GIF_BYTES)
		write_bytes(lib.path_join("Coast/Loop.ogv"), fake_ogv())
		t.copy_file(jpg, lib.path_join("Coast/Loop.jpg")) # sibling poster of Loop.ogv: hidden
		t.copy_file(jpg, lib.path_join("Root Copy - 5x5.jpg"))
		t.write_text(lib.path_join("Cave/notes.txt"), "not a map")
	for folder: String in TOKENS:
		var i := 0
		for f: String in TOKENS[folder]:
			write_png(base.path_join(folder).path_join(f), 24, Color.from_hsv(0.1 * i, 0.7, 0.9))
			i += 1
	return base


static func write_png(path: String, px: int, color: Color) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var img := Image.create(px, px, false, Image.FORMAT_RGBA8)
	img.fill(color)
	img.save_png(path)


## A PNG of random pixels (real decode work for the async-thumbnail checks).
static func write_noise_png(path: String, px: int) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var bytes := Crypto.new().generate_random_bytes(px * px * 3)
	var img := Image.create_from_data(px, px, false, Image.FORMAT_RGB8, bytes)
	img.save_png(path)


static func write_bytes(path: String, bytes: PackedByteArray) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(bytes)
	f.close()


## Minimal "ftyp" box: sniffs as an MP4 (nothing decodes it).
static func fake_mp4() -> PackedByteArray:
	var b := PackedByteArray([0, 0, 0, 0x14])
	b.append_array("ftypisom".to_ascii_buffer())
	b.append_array([0, 0, 0, 1])
	b.append_array("isom".to_ascii_buffer())
	return b


static func fake_ogv() -> PackedByteArray:
	var b := "OggS".to_ascii_buffer()
	b.resize(28)
	b.append_array("\u0080theora".to_utf8_buffer())
	return b
