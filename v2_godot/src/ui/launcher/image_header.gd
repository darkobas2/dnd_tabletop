class_name ImageHeader
extends RefCounted

## Pixel size of an image from its file header, without decoding it (JPEG, PNG, GIF, WebP, BMP).


## Vector2i.ZERO when the size cannot be read.
static func read_size(path: String) -> Vector2i:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return Vector2i.ZERO
	var head := f.get_buffer(32)
	if head.size() < 10:
		return Vector2i.ZERO
	if head[0] == 0x47 and head[1] == 0x49 and head[2] == 0x46:
		return Vector2i(head[6] | (head[7] << 8), head[8] | (head[9] << 8))
	if head[0] == 0x89 and head[1] == 0x50 and head.size() >= 24:
		return Vector2i(_be32(head, 16), _be32(head, 20))
	if head[0] == 0x42 and head[1] == 0x4D and head.size() >= 26:
		return Vector2i(_le32(head, 18), absi(_le32(head, 22)))
	if head[0] == 0xFF and head[1] == 0xD8:
		return _jpeg_size(f)
	if head.size() >= 16 and head[0] == 0x52 and head[1] == 0x49 and head[8] == 0x57 and head[9] == 0x45:
		return _webp_size(f, head)
	return Vector2i.ZERO


## Walks the JPEG marker chain to the first SOFn segment (EXIF/ICC blocks may sit before it).
static func _jpeg_size(f: FileAccess) -> Vector2i:
	f.seek(2)
	var length := f.get_length()
	while f.get_position() + 4 <= length:
		var marker := f.get_8()
		if marker != 0xFF:
			continue
		var kind := f.get_8()
		if kind == 0xFF:
			f.seek(f.get_position() - 1)
			continue
		if kind == 0xD8 or kind == 0x01 or (kind >= 0xD0 and kind <= 0xD7):
			continue
		if kind == 0xD9 or kind == 0xDA:
			return Vector2i.ZERO
		var seg_len := (f.get_8() << 8) | f.get_8()
		if kind in [0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC6, 0xC7, 0xC9, 0xCA, 0xCB, 0xCD, 0xCE, 0xCF]:
			f.get_8() # precision
			var h := (f.get_8() << 8) | f.get_8()
			var w := (f.get_8() << 8) | f.get_8()
			return Vector2i(w, h)
		f.seek(f.get_position() + seg_len - 2)
	return Vector2i.ZERO


static func _webp_size(f: FileAccess, head: PackedByteArray) -> Vector2i:
	var chunk := head.slice(12, 16).get_string_from_ascii()
	f.seek(20)
	match chunk:
		"VP8X":
			var b := f.get_buffer(10)
			if b.size() < 10:
				return Vector2i.ZERO
			return Vector2i(1 + (b[4] | (b[5] << 8) | (b[6] << 16)), 1 + (b[7] | (b[8] << 8) | (b[9] << 16)))
		"VP8L":
			var b := f.get_buffer(5)
			if b.size() < 5 or b[0] != 0x2F:
				return Vector2i.ZERO
			var bits := b[1] | (b[2] << 8) | (b[3] << 16) | (b[4] << 24)
			return Vector2i(1 + (bits & 0x3FFF), 1 + ((bits >> 14) & 0x3FFF))
		"VP8 ":
			var b := f.get_buffer(10)
			if b.size() < 10:
				return Vector2i.ZERO
			return Vector2i((b[6] | (b[7] << 8)) & 0x3FFF, (b[8] | (b[9] << 8)) & 0x3FFF)
	return Vector2i.ZERO


static func _be32(b: PackedByteArray, i: int) -> int:
	return (b[i] << 24) | (b[i + 1] << 16) | (b[i + 2] << 8) | b[i + 3]


static func _le32(b: PackedByteArray, i: int) -> int:
	var v := b[i] | (b[i + 1] << 8) | (b[i + 2] << 16) | (b[i + 3] << 24)
	return v - 0x100000000 if v >= 0x80000000 else v
