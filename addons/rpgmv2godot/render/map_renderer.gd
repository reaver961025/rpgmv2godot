@tool
class_name RPGMVMapRenderer
extends RefCounted
## Renders an RPG Maker MV/MZ map exactly as the engine does
## (Tilemap.Renderer._paintTiles, rpg_core.js 1.6 / rmmz_core.js),
## producing a Godot [Image] you can save as PNG or preview in the editor.
##
## What is reproduced:
##   - layers 0..3 split into lower/upper by the star flag (0x10)
##   - shadow layer (z=4) as black 50% alpha quadrants
##   - A2 counter ("table") bottom half composition + table edge from the
##     tile above (_drawTableEdge)
##   - autotile shapes with FLOOR/WALL/WATERFALL tables and animated
##     water [0,1,2,1] / waterfalls (frame % 3)
##   - event sprites (front frame) or event tiles
##
## Usage:
##   var r := RPGMVMapRenderer.new()
##   r.project = project
##   var img := r.render_map(19)
##   r.save_png(img, "res://out/Map019.png")

const TS := 48
const Q := 24
const TABLE_EDGE := 10000

var project: RPGMVProject
var frame: int = 0
var render_events: bool = true
var shadow_alpha: float = 0.5
var bg := Color(0, 0, 0, 0)

var warnings: PackedStringArray = []


## Render [code]map_id[/code] to an RGBA Image (w*48 x h*48).
func render_map(map_id: int) -> Image:
	var m: Dictionary = project.get_map(map_id)
	if m.is_empty():
		return _empty(1, 1)
	return render_map_data(m)


## Render a raw map Dictionary.
func render_map_data(m: Dictionary) -> Image:
	var w := int(m.get("width", 0))
	var h := int(m.get("height", 0))
	if w <= 0 or h <= 0:
		return _empty(1, 1)
	var tileset_id := int(m.get("tilesetId", 0))
	var data: Array = m.get("data", [])
	var img := _empty(w * TS, h * TS)
	if bg.a > 0.0:
		img.fill(bg)
	var tileset := project.get_tileset(tileset_id)
	var names: Array = tileset.get("tilesetNames", [])
	var flags: Array = tileset.get("flags", [])
	var sheets := _load_sheets(names)
	_current_flags = flags

	for y in h:
		for x in w:
			_paint_cell(img, data, w, h, x, y, flags, sheets)

	if render_events:
		for e in m.get("events", []):
			if e is Dictionary and not e.is_empty():
				_draw_event(img, e, names, flags, sheets, tileset_id)
	return img


## Save to PNG. Returns the path written, or "" on failure.
func save_png(img: Image, path: String) -> String:
	if img == null:
		return ""
	var err := img.save_png(path)
	if err != OK:
		push_warning("rpgmv2godot: save_png failed for %s (err %d)" % [path, err])
		return ""
	return path


# ------------------------------------------------------------------ internals

func _empty(w: int, h: int) -> Image:
	return Image.create(w, h, false, Image.FORMAT_RGBA8)


func _load_sheets(names: Array) -> Array:
	var sheets: Array = []
	for n in names:
		sheets.append(project.get_sheet(str(n)))
	return sheets


func _flag(flags: Array, tile_id: int, bit: int) -> bool:
	return tile_id > 0 and tile_id < flags.size() and bool(int(flags[tile_id]) & bit)


func _is_higher(tile_id: int, flags: Array) -> bool:
	return _flag(flags, tile_id, RPGMVTileCodec.FLAG_STAR)


func _is_table(tile_id: int, flags: Array) -> bool:
	# A2 (2816..4351) with the counter flag 0x80
	return tile_id >= RPGMVTileCodec.TILE_ID_A2 and tile_id < RPGMVTileCodec.TILE_ID_A3 \
		and _flag(flags, tile_id, RPGMVTileCodec.FLAG_COUNTER)


func _is_shadowing(tile_id: int) -> bool:
	return tile_id >= RPGMVTileCodec.TILE_ID_A3 and tile_id < RPGMVTileCodec.TILE_MAX


## _paintTiles of ONE cell: lower stack (with shadow + table edge), upper stack.
func _paint_cell(img: Image, data: Array, w: int, h: int, x: int, y: int,
		flags: Array, sheets: Array) -> void:
	var size := w * h
	if data.size() < size * 6:
		return
	var base := y * w + x
	var t0 := int(data[base])
	var t1 := int(data[size + base])
	var t2 := int(data[2 * size + base])
	var t3 := int(data[3 * size + base])
	var bits := int(data[4 * size + base])
	var upper1 := 0
	if y > 0:
		upper1 = int(data[size + (y - 1) * w + x])
	var lower: Array = []
	var upper: Array = []
	# Engine order inside _paintTiles: t0, t1 (lower/higher), shadow (z=4),
	# table edge, then t2, t3.
	for t in [t0, t1]:
		if _is_higher(t, flags):
			upper.append(t)
		else:
			lower.append(t)
	lower.append(-bits)  # shadow layer drawn between layer 1 and layer 2
	if _is_table(upper1, flags) and not _is_table(t1, flags) and not _is_shadowing(t0):
		lower.append(TABLE_EDGE + upper1)
	for t in [t2, t3]:
		if _is_higher(t, flags):
			upper.append(t)
		else:
			lower.append(t)

	for lt in lower:
		if lt < 0:
			_draw_shadow(img, bits, x, y)
		elif lt >= TABLE_EDGE:
			_draw_table_edge(img, sheets, lt - TABLE_EDGE, x, y)
		else:
			_draw_tile(img, sheets, lt, x, y)
	for ut in upper:
		_draw_tile(img, sheets, ut, x, y)


## _drawTile: normal (B-E, A5) or autotile.
func _draw_tile(img: Image, sheets: Array, tile_id: int, x: int, y: int) -> void:
	if tile_id <= 0 or tile_id >= RPGMVTileCodec.TILE_MAX:
		return
	if tile_id < RPGMVTileCodec.TILE_ID_A1:
		var set_num: int
		if tile_id >= RPGMVTileCodec.TILE_ID_A5:
			set_num = RPGMVTileCodec.SHEET_INDEX_A5
		else:
			set_num = 5 + tile_id / 256  # B..E sheets
		var src: Image = sheets[set_num] if set_num < sheets.size() else null
		if src == null:
			return
		var origin := RPGMVTileCodec.plain_tile_origin(tile_id)
		_blt(img, src, origin.x, origin.y, TS, TS, x * TS, y * TS)
		return
	# ---- autotile
	var ks := RPGMVTileCodec.kind_and_shape(tile_id)
	var kind: int = ks.x
	var shape: int = ks.y
	var sheet: Image = sheets[RPGMVTables.sheet_for_kind(kind)] \
		if RPGMVTables.sheet_for_kind(kind) < sheets.size() else null
	if sheet == null:
		return
	var block := RPGMVTables.autotile_block(kind, shape, frame)
	var bx: int = block.x
	var by: int = block.y
	var table: Array
	match block.z:
		0: table = RPGMVTables.FLOOR
		1: table = RPGMVTables.WALL
		2: table = RPGMVTables.WATERFALL
	if shape >= table.size():
		return
	var is_table := _is_table(tile_id, _current_flags)
	for i in 4:
		var qu: Array = table[shape][i]
		var qsx: int = qu[0]
		var qsy: int = qu[1]
		var sx := (bx * 2 + qsx) * Q
		var sy := (by * 2 + qsy) * Q
		var dx := x * TS + (i % 2) * Q
		var dy := y * TS + (i / 2) * Q
		if is_table and (qsy == 1 or qsy == 5):
			# _drawAutotile table branch: full table-surface quadrant, then the
			# lower half overdrawn with the (mirrored) quadrant top. The first
			# blit is a FULL quadrant (q x q in rpg_core.js); when the mirror
			# source is transparent the surface must stay visible below it.
			var qsx2: int = qsx if qsy == 5 else [0, 3, 2, 1][qsx]
			_blt(img, sheet, (bx * 2 + qsx2) * Q, (by * 2 + 3) * Q, Q, Q, dx, dy)
			_blt(img, sheet, sx, sy, Q, int(Q / 2.0), dx, dy + int(Q / 2.0))
		else:
			_blt(img, sheet, sx, sy, Q, Q, dx, dy)


## flags of the map being rendered (set by render_map_data)
var _current_flags: Array = []


## _drawShadow: bits 0..3 = quadrants (0 = bottom-left ... engine order).
func _draw_shadow(img: Image, bits: int, x: int, y: int) -> void:
	if bits & 0x0F == 0:
		return
	for i in 4:
		if bits & (1 << i):
			var sh := Image.create(Q, Q, false, Image.FORMAT_RGBA8)
			sh.fill(Color(0, 0, 0, shadow_alpha))
			img.blend_rect(sh, Rect2i(0, 0, Q, Q), Vector2i(x * TS + (i % 2) * Q, y * TS + (i / 2) * Q))


## _drawTableEdge: bottom 12 px of the cell above, drawn on this cell.
func _draw_table_edge(img: Image, sheets: Array, tile_id: int, x: int, y: int) -> void:
	if tile_id < RPGMVTileCodec.TILE_ID_A2 or tile_id >= RPGMVTileCodec.TILE_ID_A3:
		return
	var ks := RPGMVTileCodec.kind_and_shape(tile_id)
	var kind: int = ks.x
	var shape: int = ks.y
	if RPGMVTables.sheet_for_kind(kind) >= sheets.size():
		return
	var sheet: Image = sheets[1]  # A2 sheet
	if sheet == null or shape >= RPGMVTables.FLOOR.size():
		return
	var bx := (kind % 8) * 2
	var by := (kind / 8 - 2) * 3
	for i in 2:
		var qu: Array = RPGMVTables.FLOOR[shape][2 + i]
		_blt(img, sheet, (bx * 2 + qu[0]) * Q, (by * 2 + qu[1]) * Q + int(Q / 2.0),
			Q, int(Q / 2.0), x * TS + (i % 2) * Q, y * TS)


## Engine blit with clipping to source bounds; draws only the overlapped part.
func _blt(canvas: Image, src: Image, sx: int, sy: int, w: int, h: int,
		dx: int, dy: int) -> void:
	var x0 := maxi(0, sx)
	var y0 := maxi(0, sy)
	var x1 := mini(src.get_width(), sx + w)
	var y1 := mini(src.get_height(), sy + h)
	if x0 >= x1 or y0 >= y1:
		return
	canvas.blend_rect(src, Rect2i(x0, y0, x1 - x0, y1 - y0),
		Vector2i(dx + x0 - sx, dy + y0 - sy))


## Event visual: first page image (character sheet frame or tile).
func _draw_event(img: Image, e: Dictionary, names: Array, flags: Array,
		sheets: Array, tileset_id: int) -> void:
	var pages: Array = []
	for p in e.get("pages", []):
		if p is Dictionary and not p.is_empty():
			pages.append(p)
	if pages.is_empty():
		return
	var image: Dictionary = pages[0].get("image", {})
	var x := int(e.get("x", 0))
	var y := int(e.get("y", 0))
	var cname := str(image.get("characterName", ""))
	if cname != "":
		var sheet := project.get_character(cname)
		if sheet == null:
			return
		# "$" anywhere in the name = big single-character sheet
		# (ImageManager.isBigCharacter; covers "!$Light1" style names).
		var big := cname.contains("$")
		_draw_character_frame(img, sheet, big, int(image.get("characterIndex", 0)),
			x, y, int(image.get("pattern", 1)), int(image.get("direction", 2)))
	elif int(image.get("tileId", 0)) > 0:
		_draw_tile(img, sheets, int(image["tileId"]), x, y)


## One frame of a character sheet at the engine position (centered,
## bottom-aligned to the cell below).
func _draw_character_frame(img: Image, sheet: Image, big: bool, char_index: int,
		x: int, y: int, pattern: int, direction: int) -> void:
	var pw := sheet.get_width() / 3 if big else sheet.get_width() / 12
	var ph := sheet.get_height() / 4 if big else sheet.get_height() / 8
	var blk_x := 0 if big else (char_index % 4) * 3
	var blk_y := 0 if big else (char_index / 4) * 4
	var row_y := (direction - 2) / 2
	var sx := (blk_x + pattern) * pw
	var sy := (blk_y + row_y) * ph
	var dx := x * TS + ((TS - pw) >> 1)  # floor div (ref: Python //2, engine ~round-half-down)
	var dy := (y + 1) * TS - ph
	_blt(img, sheet, sx, sy, pw, ph, maxi(0, dx), maxi(0, dy))
