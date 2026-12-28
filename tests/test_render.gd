extends SceneTree
## Test 1: load the real MV game, render Map001 and Map019, save PNGs.
const TestUtil = preload("res://tests/util.gd")

func _init():
	var api = load("res://addons/rpgmv2godot/api/rpgmv2godot.gd").new()
	var err: String = api.open_project(TestUtil.game_dir())
	if err != "":
		print("FAIL open: ", err)
		quit(1)
		return
	print("project open: data=", api.project.data_dir, " maps=", api.project.map_ids().size())

	DirAccess.make_dir_recursive_absolute("res://out")
	var p1: String = api.render_map_png(1, "res://out/Map001.png", {"events": true})
	print("Map001 -> ", p1)
	var p19: String = api.render_map_png(19, "res://out/Map019.png", {"events": true})
	print("Map019 -> ", p19)

	for p in ["res://out/Map001.png", "res://out/Map019.png"]:
		var img := Image.new()
		var e := img.load(p)
		if e != OK:
			print("FAIL load back ", p)
			quit(1)
			return
		var solid := 0
		for y in img.get_height():
			for x in img.get_width():
				if img.get_pixel(x, y).a > 0.01:
					solid += 1
		print(p, " size=", img.get_size(), " solid_px=", solid)
		if solid < 1000:
			print("FAIL: looks empty: ", p)
			quit(1)
			return
	print("TEST1 OK")
	quit(0)
