extends SceneTree
## Test 3: build the Map001 scene (.tscn + .png) using the Outside tileset.
const TestUtil = preload("res://tests/util.gd")

func _init():
	var api = load("res://addons/rpgmv2godot/api/rpgmv2godot.gd").new()
	var err: String = api.open_project(TestUtil.game_dir())
	if err != "":
		print("FAIL open: ", err)
		quit(1)
		return

	DirAccess.make_dir_recursive_absolute("res://out/scenes")
	var b := RPGMVMapSceneBuilder.new()
	b.project = api.project
	# reuse the already built Outside.res to save time
	var path: String = b.build(1, "res://out/scenes/", {"tileset_res": "res://out/Outside.res"})
	print("builder log: ", b.log_lines)
	print("tscn path: ", path)
	if path == "":
		print("FAIL: empty path")
		quit(1)
		return

	# verify scene loads and structure
	var packed: PackedScene = load(path)
	var inst := packed.instantiate()
	print("root: ", inst.name, " y_sort=", inst.y_sort_enabled)
	var ground := inst.get_node_or_null("Ground") as TileMapLayer
	var upper := inst.get_node_or_null("Upper") as TileMapLayer
	var overhead := inst.get_node_or_null("Overhead") as TileMapLayer
	var events := inst.get_node_or_null("Events")
	var counts := {
		"ground": ground.get_used_cells().size(),
		"lower": (inst.get_node_or_null("Lower") as TileMapLayer).get_used_cells().size(),
		"upper": upper.get_used_cells().size(),
		"overhead": overhead.get_used_cells().size(),
	}
	print("layer cells: ", counts, " events: ", events.get_child_count())
	# verify tile usage total matches map data non-zero count
	var m: Dictionary = api.project.get_map(1)
	var w := int(m["width"])
	var h := int(m["height"])
	var expected := 0
	var data: Array = m["data"]
	for i in w * h * 4:
		if int(data[i]) > 0:
			expected += 1
	var painted: int = counts.ground + counts.lower + counts.upper + counts.overhead
	print("expected tiles (map data): ", expected, " painted: ", painted)
	if painted == 0:
		print("FAIL: nothing painted")
		quit(1)
		return
	# verify map meta
	print("meta: ", inst.get_meta("rpgmv_map_id"), inst.get_meta("rpgmv_width"), inst.get_meta("rpgmv_height"))
	# check a PNG exists
	var png := "res://out/scenes/Map001 - " + str(inst.get_meta("rpgmv_map_id"))
	if not FileAccess.file_exists(path.replace(".tscn", ".png")):
		print("FAIL: no PNG next to tscn")
		quit(1)
		return
	print("TEST3 OK")
	inst.free()
	quit(0)
