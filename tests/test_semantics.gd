extends SceneTree
## Task 3 test: tile semantics (bidirectional AI interface).
## 1) catalog build with descriptions (structure + material + overrides)
## 2) describe / search / resolve round-trip
## 3) analyze a real map (text + ASCII layers)
## 4) generate a map from a recipe with auto-shaped terrain regions,
##    render it to PNG and verify autotile shapes follow RM rules
## 5) overrides honored
const TestUtil = preload("res://tests/util.gd")

const TS_A2_FLOOR := 2816            # A2_00: kind 16, shape 0


func _init():
	var api = load("res://addons/rpgmv2godot/api/rpgmv2godot.gd").new()
	var err: String = api.open_project(TestUtil.game_dir())
	if err != "":
		print("FAIL open: ", err)
		quit(1)
		return

	# ---- 1. catalog ---------------------------------------------------------
	var cat: Dictionary = api.tile_catalog(2)
	var tiles: Array = cat["tiles"]
	var kinds: Dictionary = cat["kinds"]
	print("catalog: tileset=", cat["tileset_name"], " kinds=", kinds.size(),
		" tiles=", tiles.size())
	if kinds.size() == 0 or tiles.size() < 3000:
		print("FAIL catalog too small")
		quit(1)
		return
	# autotile + plain tiles both present
	var plain_count := 0
	for t in tiles:
		if int(t["kind"]) < 0:
			plain_count += 1
	print("plain tiles: ", plain_count)
	if plain_count < 100:
		print("FAIL plain tiles missing")
		quit(1)
		return

	# ---- 2. describe / search round-trip ------------------------------------
	var d: String = api.describe_tile(2, TS_A2_FLOOR)
	print("describe mv:", TS_A2_FLOOR, " -> ", d)
	if not d.contains("A2") or not d.contains("floor") or not d.contains("shape 0"):
		print("FAIL describe_tile content")
		quit(1)
		return
	var dt: String = api.describe_terrain(2, "A2_00")
	if not dt.contains("A2_00"):
		print("FAIL describe_terrain: ", dt)
		quit(1)
		return
	var hits: Array = api.search_tiles(2, "waterfall", 10)
	print("search 'waterfall': ", hits.size(), " hits")
	if hits.is_empty():
		print("FAIL search waterfall")
		quit(1)
		return
	var sem := RPGMVTileSemantics.new()
	sem.project = api.project
	if sem.resolve_ref(2, "A2_00") != TS_A2_FLOOR:
		print("FAIL resolve_ref A2_00 -> ", sem.resolve_ref(2, "A2_00"))
		quit(1)
		return
	if sem.resolve_ref(2, "mv:%d" % TS_A2_FLOOR) != TS_A2_FLOOR:
		print("FAIL resolve_ref mv")
		quit(1)
		return

	# ---- 3. analyze Map001 ---------------------------------------------------
	var an: Dictionary = api.analyze_map(1)
	if an.is_empty():
		print("FAIL analyze")
		quit(1)
		return
	var text: String = RPGMVMapAnalyzer.new().to_text()  # not run; use api text below
	text = api.analyze_map_text(1)
	print(text.substr(0, 700))
	var layer0: Dictionary = an["layers"][0]
	var total_terrain_cells := 0
	for t in layer0["terrains"]:
		total_terrain_cells += int(t["cells"])
	if total_terrain_cells == 0:
		print("FAIL layer0 has no terrain cells")
		quit(1)
		return
	var analyzer := RPGMVMapAnalyzer.new()
	analyzer.project = api.project
	analyzer.analyze_map(1)
	var ascii_layers: String = analyzer.ascii_layers()
	if not ascii_layers.contains("\n") or ascii_layers.length() < 50:
		print("FAIL ascii layers")
		quit(1)
		return
	print("ANALYZE OK: map=", an["map"]["name"], " events=", an["events"].size(),
		" layer0 terrains=", layer0["terrains"].size())

	# ---- 4. recipe generation --------------------------------------------------
	var recipe := {
		"name": "AI Test Square",
		"width": 12, "height": 9,
		"tileset": 2,
		"map_id": 900,
		"ops": [
			{"layer": 0, "fill": "A2_00"},
			{"layer": 0, "terrain": "A2_01", "rects": [[3, 3, 5, 4]]},
			{"layer": 2, "tile": "A3_00", "rects": [[0, 0, 3, 3]]},
		],
		"events": [
			{"name": "to_19", "x": 6, "y": 4, "transfer": [19, 5, 6]},
		],
	}
	var gen: Dictionary = api.generate_map(recipe)
	if gen.is_empty():
		print("FAIL generate")
		quit(1)
		return
	var new_id := int(gen["mapId"])
	print("generated Map", new_id, " ", gen["name"])

	# verify the interior autotile shapes follow the RM rules
	var data: Array = gen["data"]
	var w := int(gen["width"])
	var h := int(gen["height"])
	var size := w * h
	# cell (5,5) is interior of the A2_01 rect (3..7, 3..6): kind 17, shape 0
	var interior := int(data[0 * size + 5 * w + 5])
	var ks := RPGMVTileCodec.kind_and_shape(interior)
	if ks.x != 17 or ks.y != 0:
		print("FAIL interior shape: kind=", ks.x, " shape=", ks.y)
		quit(1)
		return
	# cell (1,1) is untouched fill: kind 16, shape 0
	var pure_fill := int(data[0 * size + 1 * w + 1])
	var ksf := RPGMVTileCodec.kind_and_shape(pure_fill)
	if ksf.x != 16 or ksf.y != 0:
		print("FAIL pure fill: ", ksf)
		quit(1)
		return
	# cell (3,5): left edge of the A2_01 region
	var edge := int(data[0 * size + 3 * w + 5])
	var ks2 := RPGMVTileCodec.kind_and_shape(edge)
	if ks2.x != 17:
		print("FAIL edge kind: ", ks2)
		quit(1)
		return
	# widened neighbor (2,5): A2_00 re-solved with the right edge exposed
	var widened := int(data[0 * size + 2 * w + 5])
	var ksw := RPGMVTileCodec.kind_and_shape(widened)
	if ksw.x != 16 or ksw.y == 0:
		print("FAIL widened neighbor re-shaping: ", ksw)
		quit(1)
		return
	print("autoshape OK: interior=", ks, " fill=", ksf, " edge=", ks2,
		" widened=", ksw)

	# transfers: the generated event must be discoverable
	var transfers: Array = api.find_transfers(new_id)
	if transfers.is_empty() or int(transfers[0]["target_map"]) != 19:
		print("FAIL generated transfers: ", transfers)
		quit(1)
		return
	print("transfer OK -> map ", transfers[0]["target_map"])

	# render the generated map to PNG
	var png: String = api.render_map_png(new_id, "res://rpgmv_out/Map900_AI.png")
	print("render -> ", png)
	if png == "":
		print("FAIL render generated map")
		quit(1)
		return

	# round-trip: analyze the generated map and find the painted terrains back
	var an2: Dictionary = api.analyze_map(new_id)
	var refs := {}
	for t in an2["layers"][0]["terrains"]:
		refs[t["ref"]] = true
	if not refs.has("A2_00") or not refs.has("A2_01"):
		print("FAIL round-trip analysis of generated map: ", refs)
		quit(1)
		return
	print("round-trip OK: analyzed generated map sees ", refs.keys())

	# ---- 5. overrides ----------------------------------------------------------
	var sem2 := RPGMVTileSemantics.new()
	sem2.project = api.project
	# simulate an override file by calling _override_for through the public path:
	var ov: String = sem2._override_for({"DarkFantasy_Inside_A2": {"A2_00": "the tavern floorboards"}}, 16, -1)
	if ov != "the tavern floorboards":
		print("FAIL override resolution: ", ov)
		quit(1)
		return
	print("override OK")

	# ---- 6. vocabulary export ---------------------------------------------------
	var vocab: Dictionary = api.export_tile_vocabulary(2, "res://rpgmv_out")
	print("vocabulary -> ", vocab["vocabulary"])
	print("catalog -> ", vocab["catalog"])
	if not FileAccess.file_exists(vocab["vocabulary"]) or not FileAccess.file_exists(vocab["catalog"]):
		print("FAIL vocabulary export")
		quit(1)
		return

	print("TEST-SEMANTICS OK")
	quit(0)
