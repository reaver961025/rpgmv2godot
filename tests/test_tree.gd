extends SceneTree
const TestUtil = preload("res://tests/util.gd")
func _init():
	var api = load("res://addons/rpgmv2godot/api/rpgmv2godot.gd").new()
	api.open_project(TestUtil.game_dir())
	var tree: RPGMVMapTree = api.build_map_tree()
	print("nodes: ", tree.nodes.size(), " roots: ", tree.roots.size())
	print("transfers total: ", tree.transfers.size())
	var t19: Array = tree.transitions_for(19)
	print("Map019 transitions: ", t19.size())
	for t in t19.slice(0, 5):
		print("  ", t)
	var txt: String = tree.to_text()
	var lines: Array = txt.split("\n")
	print("tree text lines: ", lines.size())
	print(lines.slice(0, 8))
	if tree.nodes.size() < 300 or tree.transfers.size() < 100:
		print("FAIL"); quit(1); return
	print("TEST5 OK")
	quit(0)
