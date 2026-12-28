extends SceneTree
## Headless CLI entry: godot --headless --path <project> -s addons/rpgmv2godot/cli/cli.gd -- <args>
## Commands: open <dir> | render <map_id> [--out x.png] | render-all |
## tileset <id> | scene <map_id> | chars <name> | tree

var argv: PackedStringArray = []
var api: Node


func _init() -> void:
	argv = OS.get_cmdline_user_args()
	if argv.is_empty():
		_usage()
		quit(0)
		return
	var cmd: String = argv[0]
	var dir := _arg_after("--project")
	if dir == "":
		dir = _arg_after("open")
	if dir == "":
		dir = "."
	api = load("res://addons/rpgmv2godot/api/rpgmv2godot.gd").new()
	var err: String = api.open_project(dir)
	if err != "":
		print("ERROR open: ", err)
		quit(1)
		return
	print("open: ", dir, " (", api.project.map_ids().size(), " maps)")
	match cmd:
		"open":
			print("OK")
		"render":
			var id := int(_arg_after("render"))
			var out: String = _arg_after("--out")
			if out == "":
				out = "rpgmv_out/Map%03d.png" % id
			DirAccess.make_dir_recursive_absolute(out.get_base_dir())
			print("-> ", api.render_map_png(id, out))
		"render-all":
			var out_dir: String = _arg_after("--out-dir")
			if out_dir == "": out_dir = "rpgmv_out"
			var n := 0
			for p in api.render_all_maps_png(out_dir):
				n += 1
			print("rendered ", n)
		"tileset":
			var id := int(_arg_after("tileset"))
			print("-> ", api.build_tileset(id, "rpgmv_out/tilesets"))
		"scene":
			var id := int(_arg_after("scene"))
			print("-> ", api.build_map_scene(id, "rpgmv_out/scenes"))
		"chars":
			var name: String = _arg_after("chars")
			print("-> ", api.build_character(name, "rpgmv_out/characters"))
		"tree":
			var tree: RPGMVMapTree = api.build_map_tree()
			print(tree.to_text())
			print("transfers: ", tree.transfers.size())
		_:
			_usage()
	quit(0)


func _arg_after(flag: String) -> String:
	for i in argv.size():
		if argv[i] == flag and i + 1 < argv.size():
			return argv[i + 1]
	return ""


func _usage() -> void:
	print("""rpgmv2godot CLI
usage: godot --headless --path <godot-project> -s addons/rpgmv2godot/cli/cli.gd -- <command> [args]
commands:
  open <dir>              open MV/MZ project
  render <id> [--out f]   one map -> png
  render-all [--out-dir d]
  tileset <id>            build tileset .res
  scene <id>              build map .tscn + png
  chars <name>            build character frames
  tree                    print map tree + transitions
common: --project <dir> to set the source project""")
