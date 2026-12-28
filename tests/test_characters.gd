extends SceneTree
const TestUtil = preload("res://tests/util.gd")
func _init():
	var api = load("res://addons/rpgmv2godot/api/rpgmv2godot.gd").new()
	api.open_project(TestUtil.game_dir())
	var b := RPGMVCharacterBuilder.new()
	b.project = api.project
	DirAccess.make_dir_recursive_absolute("res://out/characters")
	var p1: String = b.build("Actor1", "res://out/characters", {})
	print("Actor1 -> ", p1, " log: ", b.log_lines)
	var p2: String = b.build("!Other2", "res://out/characters", {})
	print("!Other2 -> ", p2)
	# verify frames
	var f: SpriteFrames = load(p1)
	print("animations: ", f.get_animation_names())
	print("frames idle_down: ", f.get_frame_count("idle_down"), " walk_down: ", f.get_frame_count("walk_down"))
	var n = RPGMVCharacterBuilder.make_node(f, "down", Vector2i(3, 4))
	print("node anim: ", n.animation, " pos: ", n.position)
	if f.get_frame_count("walk_down") != 4 or f.get_frame_count("idle_down") != 1:
		print("FAIL frames"); quit(1); return
	print("TEST4 OK")
	quit(0)
