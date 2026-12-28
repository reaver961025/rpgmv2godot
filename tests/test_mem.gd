extends SceneTree
## Debug: find the memory hotspot in tileset building.
const TestUtil = preload("res://tests/util.gd")

func _init():
	print("MEM start: ", _mem())
	var api = load("res://addons/rpgmv2godot/api/rpgmv2godot.gd").new()
	var err: String = api.open_project(TestUtil.game_dir())
	print("MEM after open: ", _mem())
	var b := RPGMVTilesetBuilder.new()
	b.project = api.project
	var names: Array = api.project.get_tileset(2).get("tilesetNames", [])
	var sheets := []
	for n in names:
		sheets.append(api.project.get_sheet(str(n)))
	print("MEM after sheets: ", _mem())
	var plan := b._plan_atlas(names, sheets)
	print("plan entries: ", plan["entries"].size(), " rows: ", plan["rows"])
	print("MEM after plan: ", _mem())
	var atlas := b._render_atlas(plan)
	print("atlas size: ", atlas.get_size())
	print("MEM after render: ", _mem())
	quit(0)

func _mem() -> String:
	var m := OS.get_memory_info()
	return str(m["physical"]) + " / used " + str(m.get("available", 0))
