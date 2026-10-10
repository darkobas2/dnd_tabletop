class_name QrCode
extends RefCounted

## QR Code encoder (ISO/IEC 18004): byte mode, error correction level M, versions 1-10 (up to
## 213 bytes), which covers any player URL. Pure GDScript; renders to an Image.

const MAX_VERSION := 10
## Per version (index version - 1), level M.
const DATA_CODEWORDS := [16, 28, 44, 64, 86, 108, 124, 154, 182, 216]
const EC_PER_BLOCK := [10, 16, 26, 18, 24, 16, 18, 22, 22, 26]
const BLOCKS := [[16], [28], [44], [32, 32], [43, 43], [27, 27, 27, 27], [31, 31, 31, 31],
	[38, 38, 39, 39], [36, 36, 36, 37, 37], [43, 43, 43, 43, 44]]
const ALIGN := [[], [6, 18], [6, 22], [6, 26], [6, 30], [6, 34], [6, 22, 38], [6, 24, 42], [6, 26, 46], [6, 28, 50]]
const G15 := 0x537
const G15_MASK := 0x5412
const G18 := 0x1F25
const ECC_M_BITS := 0
const PAD_BYTES := [0xEC, 0x11]

static var _gf_exp := PackedInt32Array()
static var _gf_log := PackedInt32Array()


## Encodes [param text] (UTF-8). [param mask] -1 picks the mask with the lowest penalty.
## Returns {ok, error, version, size, mask, modules: PackedByteArray (row-major, 1 = dark)}.
static func encode(text: String, mask: int = -1) -> Dictionary:
	var bytes := text.to_utf8_buffer()
	var version := 0
	for v in range(1, MAX_VERSION + 1):
		if bytes.size() <= capacity(v):
			version = v
			break
	if version == 0:
		return {"ok": false, "error": "text too long for a version %d QR code (%d bytes, at most %d)" % [
			MAX_VERSION, bytes.size(), capacity(MAX_VERSION)]}
	var size := 17 + 4 * version
	var codewords := _codewords(bytes, version)
	var base := PackedByteArray()
	base.resize(size * size)
	var reserved := PackedByteArray()
	reserved.resize(size * size)
	_function_patterns(base, reserved, size, version)
	_place_data(base, reserved, size, codewords)
	var best_modules := PackedByteArray()
	var best_mask := -1
	var best_penalty := 0
	var candidates: Array = [mask] if mask >= 0 and mask <= 7 else range(8)
	for m: int in candidates:
		var mods := _masked(base, reserved, size, m)
		_write_format(mods, size, m)
		if version >= 7:
			_write_version(mods, size, version)
		var p := penalty(mods, size)
		if best_mask < 0 or p < best_penalty:
			best_penalty = p
			best_mask = m
			best_modules = mods
	return {"ok": true, "error": "", "version": version, "size": size, "mask": best_mask, "modules": best_modules}


## Bytes a version holds in byte mode at level M.
static func capacity(version: int) -> int:
	var header_bits := 4 + (16 if version >= 10 else 8)
	@warning_ignore("integer_division")
	return (DATA_CODEWORDS[version - 1] * 8 - header_bits) / 8


## Dark modules on a light background with a [param quiet] module border, [param module_px] px each.
static func make_image(text: String, module_px: int = 8, quiet: int = 4,
		dark: Color = Color.BLACK, light: Color = Color.WHITE) -> Image:
	var q := encode(text)
	if not q["ok"]:
		return null
	var size: int = q["size"]
	var mods: PackedByteArray = q["modules"]
	var px := (size + 2 * quiet) * module_px
	var img := Image.create_empty(px, px, false, Image.FORMAT_RGB8)
	img.fill(light)
	for r in size:
		for c in size:
			if mods[r * size + c] == 1:
				img.fill_rect(Rect2i((c + quiet) * module_px, (r + quiet) * module_px, module_px, module_px), dark)
	return img


## Mask evaluation (the four ISO penalty rules); lower is better.
static func penalty(mods: PackedByteArray, size: int) -> int:
	var score := 0
	# Rule 1: runs of 5+ same-colored modules in a row or column: 3 + (length - 5) each.
	for i in size:
		var run_r := 1
		var run_c := 1
		for k in range(1, size):
			if mods[i * size + k] == mods[i * size + k - 1]:
				run_r += 1
			else:
				score += run_r - 2 if run_r >= 5 else 0
				run_r = 1
			if mods[k * size + i] == mods[(k - 1) * size + i]:
				run_c += 1
			else:
				score += run_c - 2 if run_c >= 5 else 0
				run_c = 1
		score += run_r - 2 if run_r >= 5 else 0
		score += run_c - 2 if run_c >= 5 else 0
	# Rule 2: every 2x2 block of one color: 3.
	for r in size - 1:
		for c in size - 1:
			var v := mods[r * size + c]
			if mods[r * size + c + 1] == v and mods[(r + 1) * size + c] == v and mods[(r + 1) * size + c + 1] == v:
				score += 3
	# Rule 3: 1:1:3:1:1 finder-like pattern with 4 light modules before or after it: 40.
	for i in size:
		for k in size - 10:
			if _finder_like(mods, i * size + k, 1):
				score += 40
			if _finder_like(mods, k * size + i, size):
				score += 40
	# Rule 4: 10 per 5 % the dark share is away from 50 %.
	var dark := 0
	for v in mods:
		dark += v
	score += int(absf(float(dark) / float(size * size) * 100.0 - 50.0) / 5.0) * 10
	return score


static func _finder_like(m: PackedByteArray, at: int, step: int) -> bool:
	var w := PackedByteArray()
	w.resize(11)
	for i in 11:
		w[i] = m[at + i * step]
	if not (w[1] == 0 and w[4] == 1 and w[5] == 0 and w[6] == 1 and w[9] == 0):
		return false
	var p1 := w[0] == 1 and w[2] == 1 and w[3] == 1 and w[7] == 0 and w[8] == 0 and w[10] == 0   # 10111010000
	var p2 := w[0] == 0 and w[2] == 0 and w[3] == 0 and w[7] == 1 and w[8] == 1 and w[10] == 1   # 00001011101
	return p1 or p2


static func _codewords(bytes: PackedByteArray, version: int) -> PackedByteArray:
	var data_len: int = DATA_CODEWORDS[version - 1]
	var bits := PackedByteArray()
	_push_bits(bits, 0b0100, 4)
	_push_bits(bits, bytes.size(), 16 if version >= 10 else 8)
	for b in bytes:
		_push_bits(bits, b, 8)
	_push_bits(bits, 0, mini(4, data_len * 8 - bits.size()))   # terminator
	while bits.size() % 8 != 0:
		bits.append(0)
	var data := PackedByteArray()
	for i in range(0, bits.size(), 8):
		var v := 0
		for k in 8:
			v = (v << 1) | bits[i + k]
		data.append(v)
	var pad := 0
	while data.size() < data_len:
		data.append(PAD_BYTES[pad % 2])
		pad += 1
	# Split into blocks, compute the error correction of each, interleave data then EC.
	var blocks: Array[PackedByteArray] = []
	var ecs: Array[PackedByteArray] = []
	var pos := 0
	var ec_len: int = EC_PER_BLOCK[version - 1]
	var longest := 0
	for n: int in BLOCKS[version - 1]:
		var block := data.slice(pos, pos + n)
		pos += n
		blocks.append(block)
		ecs.append(_rs_remainder(block, ec_len))
		longest = maxi(longest, n)
	var out := PackedByteArray()
	for i in longest:
		for block in blocks:
			if i < block.size():
				out.append(block[i])
	for i in ec_len:
		for ec in ecs:
			out.append(ec[i])
	return out


static func _push_bits(bits: PackedByteArray, value: int, count: int) -> void:
	for i in range(count - 1, -1, -1):
		bits.append((value >> i) & 1)


static func _gf_init() -> void:
	if not _gf_exp.is_empty():
		return
	_gf_exp.resize(512)
	_gf_log.resize(256)
	var x := 1
	for i in 255:
		_gf_exp[i] = x
		_gf_log[x] = i
		x <<= 1
		if x & 0x100:
			x ^= 0x11D
	for i in range(255, 512):
		_gf_exp[i] = _gf_exp[i - 255]


static func _gf_mul(a: int, b: int) -> int:
	if a == 0 or b == 0:
		return 0
	return _gf_exp[_gf_log[a] + _gf_log[b]]


## Reed-Solomon error correction codewords of [param data] (remainder of data(x)·x^n mod g(x)).
static func _rs_remainder(data: PackedByteArray, n: int) -> PackedByteArray:
	_gf_init()
	var gen := PackedByteArray([1])
	for i in n:
		var next := PackedByteArray()
		next.resize(gen.size() + 1)
		for k in gen.size():
			next[k] ^= gen[k]
			next[k + 1] ^= _gf_mul(gen[k], _gf_exp[i])
		gen = next
	var rem := PackedByteArray()
	rem.resize(n)
	for b in data:
		var factor := b ^ rem[0]
		rem = rem.slice(1)
		rem.append(0)
		if factor != 0:
			for k in n:
				rem[k] ^= _gf_mul(gen[k + 1], factor)
	return rem


static func _function_patterns(mods: PackedByteArray, reserved: PackedByteArray, size: int, version: int) -> void:
	for origin: Vector2i in [Vector2i(0, 0), Vector2i(0, size - 7), Vector2i(size - 7, 0)]:
		for dr in range(-1, 8):
			for dc in range(-1, 8):
				var r := origin.x + dr
				var c := origin.y + dc
				if r < 0 or c < 0 or r >= size or c >= size:
					continue
				var inside := dr >= 0 and dr <= 6 and dc >= 0 and dc <= 6
				var dark := inside and (dr == 0 or dr == 6 or dc == 0 or dc == 6 or (dr >= 2 and dr <= 4 and dc >= 2 and dc <= 4))
				mods[r * size + c] = 1 if dark else 0
				reserved[r * size + c] = 1
	var align: Array = ALIGN[version - 1]
	for r: int in align:
		for c: int in align:
			if reserved[r * size + c] == 1:
				continue
			for dr in range(-2, 3):
				for dc in range(-2, 3):
					var dark := absi(dr) == 2 or absi(dc) == 2 or (dr == 0 and dc == 0)
					mods[(r + dr) * size + c + dc] = 1 if dark else 0
					reserved[(r + dr) * size + c + dc] = 1
	for i in range(8, size - 8):
		if reserved[6 * size + i] == 0:
			mods[6 * size + i] = 1 if i % 2 == 0 else 0
			reserved[6 * size + i] = 1
		if reserved[i * size + 6] == 0:
			mods[i * size + 6] = 1 if i % 2 == 0 else 0
			reserved[i * size + 6] = 1
	for i in 9:   # format information areas (written after masking)
		reserved[8 * size + i] = 1
		reserved[i * size + 8] = 1
	for i in range(size - 8, size):
		reserved[8 * size + i] = 1
		reserved[i * size + 8] = 1
	if version >= 7:
		for i in 6:
			for k in 3:
				reserved[i * size + size - 11 + k] = 1
				reserved[(size - 11 + k) * size + i] = 1


## Zigzag placement in two-module columns from the right, skipping the timing column.
static func _place_data(mods: PackedByteArray, reserved: PackedByteArray, size: int, codewords: PackedByteArray) -> void:
	var total_bits := codewords.size() * 8
	var bit := 0
	var upward := true
	var col := size - 1
	while col > 0:
		if col == 6:
			col -= 1
		for step in size:
			var row := size - 1 - step if upward else step
			for c in [col, col - 1]:
				if reserved[row * size + c] == 1:
					continue
				var v := 0
				if bit < total_bits:
					@warning_ignore("integer_division")
					v = (codewords[bit / 8] >> (7 - bit % 8)) & 1
				mods[row * size + c] = v
				bit += 1
		upward = not upward
		col -= 2


static func _mask_bit(m: int, r: int, c: int) -> bool:
	match m:
		0: return (r + c) % 2 == 0
		1: return r % 2 == 0
		2: return c % 3 == 0
		3: return (r + c) % 3 == 0
		4:
			@warning_ignore("integer_division")
			return ((r / 2) + (c / 3)) % 2 == 0
		5: return (r * c) % 2 + (r * c) % 3 == 0
		6: return ((r * c) % 2 + (r * c) % 3) % 2 == 0
		_: return ((r * c) % 3 + (r + c) % 2) % 2 == 0


static func _masked(base: PackedByteArray, reserved: PackedByteArray, size: int, m: int) -> PackedByteArray:
	var out := base.duplicate()
	for r in size:
		for c in size:
			var i := r * size + c
			if reserved[i] == 0 and _mask_bit(m, r, c):
				out[i] ^= 1
	return out


static func _bch_digit(v: int) -> int:
	var d := 0
	while v != 0:
		d += 1
		v >>= 1
	return d


static func format_bits(mask: int) -> int:
	var data := (ECC_M_BITS << 3) | mask
	var d := data << 10
	while _bch_digit(d) - _bch_digit(G15) >= 0:
		d ^= G15 << (_bch_digit(d) - _bch_digit(G15))
	return ((data << 10) | d) ^ G15_MASK


static func version_bits(version: int) -> int:
	var d := version << 12
	while _bch_digit(d) - _bch_digit(G18) >= 0:
		d ^= G18 << (_bch_digit(d) - _bch_digit(G18))
	return (version << 12) | d


static func _write_format(mods: PackedByteArray, size: int, mask: int) -> void:
	var bits := format_bits(mask)
	for i in 15:
		var v := (bits >> i) & 1
		var r := i if i < 6 else (i + 1 if i < 8 else size - 15 + i)
		mods[r * size + 8] = v
		var c := size - i - 1 if i < 8 else (15 - i if i < 9 else 14 - i)
		mods[8 * size + c] = v
	mods[(size - 8) * size + 8] = 1   # the always-dark module


static func _write_version(mods: PackedByteArray, size: int, version: int) -> void:
	var bits := version_bits(version)
	for i in 18:
		var v := (bits >> i) & 1
		@warning_ignore("integer_division")
		var a := i / 3
		var b := i % 3 + size - 11
		mods[a * size + b] = v
		mods[b * size + a] = v
