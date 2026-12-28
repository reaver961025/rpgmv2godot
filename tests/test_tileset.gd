extends SceneTree
## Test 2: build the "Outside" tileset (id 2) of Claire's Quest MV.
const TestUtil = preload("res://tests/util.gd")

func _init():
	var api = load("res://addons/rpgmv2godot/api/rpgmv2godot.gd").new()
	var err: String = api.open_project(TestUtil.game_dir())
	if err != "":
		print("FAIL open: ", err)
		quit(1)
		return

	var b := RPGMVTilesetBuilder.new()
	b.project = api.project
	var path: String = b.build(2, "res://out/", {})
	print("builder log: ", b.log_lines)
	print("tres path: ", path)
	if path == "":
		print("FAIL build returned empty")
		quit(1)
		return

	# verify the resource loads back
	var ts: TileSet = load(path)
	print("loaded TileSet: sources=", ts.get_source_count(),
		" custom_data_layers=", ts.get_custom_data_layers_count(),
		" terrain_sets=", ts.get_terrain_sets_count())
	if ts.get_source_count() != 1:
		print("FAIL source count")
		quit(1)
		return
	var src := ts.get_source(0) as TileSetAtlasSource
	print("atlas tiles: ", src.get_tiles_count())

	# checks
	var td_checks := 0
	var collision_count := 0
	var nav_count := 0
	var terrain_count := 0
	var bt_count := 0
	var passage_roundtrip := 0
	for t in src.get_tiles_count():
		var coord: Vector2i = src.get_tile_id(t)
		var td := src.get_tile_data(coord, 0)
		if td == null:
			continue
		td_checks += 1
		if td.get_collision_polygons_count(0) > 0:
			collision_count += 1
		if td.get_navigation_polygon(0) != null:
			nav_count += 1
		if td.get_terrain_set() >= 0 and td.get_terrain() >= 0:
			terrain_count += 1
		if td.has_meta("_better_terrain"):
			bt_count += 1
		# passage round-trip: flags lookup by mv_tile_id
		var mv_id: int = td.get_custom_data("mv_tile_id")
		var f: int = api.project.tileset_flag(2, mv_id)
		if int(td.get_custom_data("passage")) == (f & 0x0F) and int(td.get_custom_data("mv_flags")) == f:
			passage_roundtrip += 1
	print("tiles with data: ", td_checks, " collision: ", collision_count,
		" nav: ", nav_count, " terrain: ", terrain_count, " bt: ", bt_count,
		" passage round-trip ok: ", passage_roundtrip)

	# better-terrain meta
	var meta: Dictionary = ts.get_meta("_better_terrain")
	print("bt terrains: ", meta.get("terrains", []).size(),
		" version: ", meta.get("version"))
	if meta.get("terrains", []).size() == 0:
		print("FAIL: no better-terrain terrains")
		quit(1)
		return

	# sanity: some tiles must have collisions (walls) and some nav (floor)
	if collision_count == 0 or nav_count == 0 or terrain_count == 0:
		print("FAIL: empty collision/nav/terrain")
		quit(1)
		return
	if passage_roundtrip < td_checks * 0.9:
		print("FAIL: passage round-trip < 90%")
		quit(1)
		return
	print("TEST2 OK")
	quit(0)
