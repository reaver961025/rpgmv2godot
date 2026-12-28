@tool
class_name RPGMVMapSceneBuilder
extends RefCounted
## Builds a full Godot scene for one RPG Maker MV/MZ map, using
## TileMapLayer nodes with y-sort and z-index configured for the MV
## render order, plus an optional PNG render of the scene.
##
## MV paint order -> Godot layers (TileMapLayer.z_index):
##   z=0   ground (layer 0 non-star)
##   z=1   layer 1-3 non-star below characters (walls/A3-A4)
##   z=2   upper non-star decorations
##   z=5   star tiles (MV 0x10 flag: drawn above characters)
## Characters use y_sort on the root so sprites sort by feet.
##
## Scene layout (root Node2D with y_sort_enabled):
##   MapRoot (y_sort_enabled)
##     Ground (TileMapLayer, z 0, collision+navigation)
##     Lower  (TileMapLayer, z 1)
##     Upper  (TileMapLayer, z 2)
##     Overhead (TileMapLayer, z 5)   - star tiles above characters
##     Events (Node2D, z 3)          - event placeholder nodes
##
## Options:
##   tileset_res: path to the .res built by RPGMVTilesetBuilder
##                (auto: builds it into out_dir when missing)
##   png: also save a PNG render of the map (default true)
##   include_events: add placeholder nodes for events (default true)

const TS := 48

var project: RPGMVProject
var log_lines: PackedStringArray = []


## Build the scene for [code]map_id[/code]; writes
## <out>/Map<id> - <name>.tscn (+ .png when options.png).
## Returns the .tscn path or "".
func build(map_id: int, out_dir: String, options: Dictionary = {}) -> String:
	var m: Dictionary = project.get_map(map_id)
	if m.is_empty():
		push_warning("rpgmv2godot: map %d not found" % map_id)
		return ""
	var w := int(m.get("width", 0))
	var h := int(m.get("height", 0))
	var tileset_id := int(m.get("tilesetId", 0))
	var tileset := project.get_tileset(tileset_id)
	if tileset.is_empty():
		push_warning("rpgmv2godot: tileset %d not found for map %d" % [tileset_id, map_id])
		return ""

	DirAccess.make_dir_recursive_absolute(out_dir)
	var include_events: bool = options.get("include_events", true)
	var with_png: bool = options.get("png", true)

	# ---- resolve the TileSet resource ------------------------------------
	var ts_res: TileSet
	var ts_path: String = options.get("tileset_res", "")
	if ts_path == "" or not ResourceLoader.exists(ts_path):
		var base := RPGMVTilesetBuilder.new()
		base.project = project
		ts_path = base.build(tileset_id, out_dir, options)
		if ts_path == "" and options.has("tileset_res"):
			push_warning("rpgmv2godot: TileSet resource missing (%s)" % ts_path)
			return ""
	ts_res = load(ts_path)

	# ---- mv tile id -> atlas coord lookup from the TileSet itself ---------
	var lookup := _build_lookup(ts_res)

	# ---- create the scene --------------------------------------------------
	var root := Node2D.new()
	root.name = _sanitize("Map%03d_%s" % [map_id, project.map_name(map_id)])
	root.set_meta("rpgmv_map_id", map_id)
	root.set_meta("rpgmv_width", w)
	root.set_meta("rpgmv_height", h)
	root.set_meta("rpgmv_tileset_id", tileset_id)
	root.y_sort_enabled = true

	var layers := _make_layer_nodes()
	layers.ground.tile_set = ts_res
	layers.lower.tile_set = ts_res
	layers.upper.tile_set = ts_res
	layers.overhead.tile_set = ts_res
	root.add_child(layers.ground)
	root.add_child(layers.lower)
	root.add_child(layers.upper)
	root.add_child(layers.overhead)
	# PackedScene.pack(root) only serializes nodes whose owner is root
	layers.ground.owner = root
	layers.lower.owner = root
	layers.upper.owner = root
	layers.overhead.owner = root

	# ---- paint tiles --------------------------------------------------------
	var flags: Array = tileset.get("flags", [])
	var data: Array = m.get("data", [])
	var size := w * h
	if data.size() >= size * 6:
		var painted := 0
		for y in h:
			for x in w:
				var base := y * w + x
				var tiles := [
					int(data[base]),
					int(data[size + base]),
					int(data[2 * size + base]),
					int(data[3 * size + base]),
				]
				for li in 4:
					var t: int = tiles[li]
					if t <= 0:
						continue
					var coord: Vector2i = lookup.get(t, Vector2i(-1, -1))
					if coord.x < 0:
						continue
					var star: bool = flags.size() > t and bool(int(flags[t]) & RPGMVTileCodec.FLAG_STAR)
					if li == 0:
						layers.ground.set_cell(Vector2i(x, y), 0, coord)
					elif star:
						layers.overhead.set_cell(Vector2i(x, y), 0, coord)
					elif RPGMVTileCodec.is_shadowing(t):
						layers.lower.set_cell(Vector2i(x, y), 0, coord)
					else:
						layers.upper.set_cell(Vector2i(x, y), 0, coord)
					painted += 1
		log_lines.append("painted %d cells" % painted)

	# ---- events as placeholders ---------------------------------------------
	if include_events:
		var ev_root := Node2D.new()
		ev_root.name = "Events"
		ev_root.z_index = 3
		root.add_child(ev_root)
		ev_root.owner = root
		for e in m.get("events", []):
			if e is Dictionary and not e.is_empty():
				var ev_node := _make_event_node(e)
				ev_root.add_child(ev_node)
				ev_node.owner = root

	# ---- save ------------------------------------------------------------------
	var scene_name := "Map%03d - %s" % [map_id, _sanitize(project.map_name(map_id))]
	var tscn_path := out_dir.path_join(scene_name + ".tscn")
	var packed := PackedScene.new()
	packed.pack(root)
	var err := ResourceSaver.save(packed, tscn_path)
	if err != OK:
		push_warning("rpgmv2godot: scene save failed (%d)" % err)
		return ""

	# ---- optional PNG ------------------------------------------------------------
	if with_png:
		var r := RPGMVMapRenderer.new()
		r.project = project
		var img := r.render_map(map_id)
		img.save_png(out_dir.path_join(scene_name + ".png"))
		log_lines.append("rendered " + scene_name + ".png")

	return tscn_path


# ---------------------------------------------------------------- internals

func _make_layer_nodes() -> Dictionary:
	var ground := TileMapLayer.new()
	ground.name = "Ground"
	ground.z_index = 0
	var lower := TileMapLayer.new()
	lower.name = "Lower"
	lower.z_index = 1
	var upper := TileMapLayer.new()
	upper.name = "Upper"
	upper.z_index = 2
	var overhead := TileMapLayer.new()
	overhead.name = "Overhead"
	overhead.z_index = 5
	return {"ground": ground, "lower": lower, "upper": upper, "overhead": overhead}


## mv_tile_id -> atlas coords, built from the TileSet's custom data
## (mv_tile_id layer) by scanning the atlas source.
func _build_lookup(ts: TileSet) -> Dictionary:
	var lookup := {}
	if ts.get_source_count() == 0:
		return lookup
	var src := ts.get_source(0) as TileSetAtlasSource
	if src == null:
		return lookup
	var layer_idx := _custom_data_index(ts, "mv_tile_id")
	if layer_idx < 0:
		push_warning("rpgmv2godot: TileSet has no mv_tile_id custom data layer")
		return lookup
	for t in src.get_tiles_count():
		var coord: Vector2i = src.get_tile_id(t)
		var td := src.get_tile_data(coord, 0)
		if td == null:
			continue
		var mv_id: int = int(td.get_custom_data("mv_tile_id"))
		if mv_id > 0:
			lookup[mv_id] = coord
	return lookup


func _custom_data_index(ts: TileSet, data_name: String) -> int:
	for i in ts.get_custom_data_layers_count():
		if ts.get_custom_data_layer_name(i) == data_name:
			return i
	return -1


## Event placeholder node: a Node2D at the tile, named after the event,
## with the event data as metadata; transfer events (command 201) get
## their targets recorded for the map-tree transition wiring.
func _make_event_node(e: Dictionary) -> Node2D:
	var node := Node2D.new()
	node.name = _sanitize("EV%03d_%s" % [int(e.get("id", 0)), str(e.get("name", ""))])
	node.position = Vector2(int(e.get("x", 0)) * TS + TS / 2.0, (int(e.get("y", 0)) + 1) * TS)
	node.set_meta("rpgmv_event_id", int(e.get("id", 0)))
	node.set_meta("rpgmv_event_name", str(e.get("name", "")))
	node.set_meta("rpgmv_event_x", int(e.get("x", 0)))
	node.set_meta("rpgmv_event_y", int(e.get("y", 0)))
	var pages: Array = []
	for p in e.get("pages", []):
		if p is Dictionary and not p.is_empty():
			pages.append(p)
	if not pages.is_empty():
		var img: Dictionary = pages[0].get("image", {})
		node.set_meta("rpgmv_character_name", str(img.get("characterName", "")))
		node.set_meta("rpgmv_character_index", int(img.get("characterIndex", 0)))
		node.set_meta("rpgmv_direction", int(img.get("direction", 2)))
		node.set_meta("rpgmv_pattern", int(img.get("pattern", 1)))
		node.set_meta("rpgmv_tile_id", int(img.get("tileId", 0)))
	# collect transfer targets (command 201) across pages
	var targets: Array = []
	for p in pages:
		for cmd in p.get("list", []):
			if cmd is Dictionary and int(cmd.get("code", 0)) == 201:
				var prm: Array = cmd.get("parameters", [])
				if prm.size() >= 3:
					targets.append({
						"map": int(prm[1]),
						"x": int(prm[2]),
						"y": int(prm[3]),
						"direction": int(prm[4]) if prm.size() > 4 else 0,
						"fade": int(prm[5]) if prm.size() > 5 else 0,
					})
	if not targets.is_empty():
		node.set_meta("rpgmv_transfers", targets)
		node.set_meta("is_transition", true)
	return node


func _sanitize(name: String) -> String:
	var out := ""
	for c in name.strip_edges():
		if c.is_valid_identifier() or c == "_" or c == "-" or (c >= "0" and c <= "9"):
			out += c
		elif c == " ":
			out += "_"
	return out if out != "" else "Node"
