class_name JoinCards
extends RefCounted

## Printable join cards (D31): a page of cards with each seat's QR code and link; private, as it holds their keys.

const DEFAULT_PATH := "user://join_cards.html"
const IMAGE_PX := 96


## The whole page for [param cards] ([{name, player, url, image}]; image: a data URI or "").
static func html(cards: Array[Dictionary]) -> String:
	var parts := PackedStringArray()
	for card in cards:
		var player := str(card.get("player", ""))
		var image := str(card.get("image", ""))
		parts.append(("<section class=\"card\"><div class=\"qr\">%s</div><div class=\"text\">"
			+ "<p class=\"app\">Interactive Tabletop</p><div class=\"head\">%s<h2>%s</h2></div>%s"
			+ "<p class=\"how\">Scan with your phone camera, or open:</p><p class=\"url\">%s</p>"
			+ "<p class=\"note\">Use the DM's Wi-Fi. Keep this card private: it opens your character.</p></div></section>") % [
				qr_svg(str(card.get("url", ""))),
				"<img class=\"art\" alt=\"\" src=\"%s\">" % image if image.begins_with("data:image/png;base64,") else "",
				_esc(str(card.get("name", ""))),
				"<p class=\"player\">Player: %s</p>" % _esc(player) if player != "" else "", _esc(str(card.get("url", "")))])
	return """<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><title>Join cards</title>
<style>
@page { size: A4; margin: 10mm; }
* { box-sizing: border-box; }
body { margin: 0; font: 11pt/1.35 system-ui, sans-serif; color: #111; background: #fff; }
.bar { padding: 8mm 10mm 2mm; display: flex; gap: 6mm; align-items: center; }
.bar button { font: inherit; padding: 2mm 5mm; }
.grid { display: grid; grid-template-columns: 1fr 1fr; padding: 0 10mm; }
.card { height: 68mm; border: 0.3mm dashed #888; padding: 5mm; display: flex; gap: 4mm; break-inside: avoid; page-break-inside: avoid; }
.qr svg { width: 40mm; height: 40mm; display: block; }
.text { min-width: 0; display: flex; flex-direction: column; }
.app { margin: 0; font-size: 8pt; letter-spacing: 0.08em; text-transform: uppercase; color: #555; }
.head { display: flex; align-items: center; gap: 2mm; margin: 1mm 0; }
.art { width: 12mm; height: 12mm; object-fit: contain; flex: none; }
h2 { margin: 0; font-size: 16pt; line-height: 1.1; overflow-wrap: anywhere; }
.player { margin: 0 0 2mm; color: #333; }
.how { margin: auto 0 0.5mm; font-size: 8pt; color: #444; }
.url { margin: 0; font: 7.5pt/1.25 ui-monospace, monospace; overflow-wrap: anywhere; }
.note { margin: 1.5mm 0 0; font-size: 7.5pt; color: #555; }
@media print { .bar { display: none; } .grid { padding: 0; } }
</style></head><body>
<div class="bar"><button onclick="window.print()">Print</button><span>%d card%s · cut along the dashed lines</span></div>
<main class="grid">%s</main>
</body></html>
""" % [cards.size(), "" if cards.size() == 1 else "s", "\n".join(parts)]


## The QR code of [param text] as inline SVG (dark modules on white, a 4-module quiet zone).
static func qr_svg(text: String) -> String:
	var q := QrCode.encode(text)
	if not q["ok"]:
		return ""
	var n: int = q["size"]
	var mods: PackedByteArray = q["modules"]
	var path := ""
	for y in n:
		var x := 0
		while x < n:
			if mods[y * n + x] == 1:
				var run := 1
				while x + run < n and mods[y * n + x + run] == 1:
					run += 1
				path += "M%d %dh%dv1h-%dz" % [x + 4, y + 4, run, run]
				x += run
			else:
				x += 1
	var size := n + 8
	return "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 %d %d\" shape-rendering=\"crispEdges\"><rect width=\"%d\" height=\"%d\" fill=\"#fff\"/><path fill=\"#000\" d=\"%s\"/></svg>" % [
		size, size, size, size, path]


## A small PNG of the image file at [param path] as a data URI ("" when there is none).
static func image_data(path: String) -> String:
	if path == "" or not FileAccess.file_exists(path):
		return ""
	var img := Image.load_from_file(path)
	if img == null or img.is_empty():
		return ""
	var k := float(IMAGE_PX) / maxf(img.get_width(), img.get_height())
	if k < 1.0:
		img.resize(maxi(1, roundi(img.get_width() * k)), maxi(1, roundi(img.get_height() * k)), Image.INTERPOLATE_LANCZOS)
	return "data:image/png;base64," + Marshalls.raw_to_base64(img.save_png_to_buffer())


## Writes the page for its owner only; the absolute path, or "" when it could not be written.
static func write(cards: Array[Dictionary], path: String = DEFAULT_PATH) -> String:
	var abs_path := ProjectSettings.globalize_path(path)
	var f := FileAccess.open(abs_path, FileAccess.WRITE)
	if f == null:
		return ""
	FileAccess.set_unix_permissions(abs_path, SeatRegistry.PRIVATE_MODE)
	var ok := f.store_string(html(cards))
	f.close()
	return abs_path if ok else ""


static func _esc(text: String) -> String:
	return text.xml_escape(true)
