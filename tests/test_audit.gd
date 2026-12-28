extends SceneTree
## Task 2 test: asset audit + purged Godot bundle.
const TestUtil = preload("res://tests/util.gd")


var LOG := "/tmp/audit_progress.log"


func _step(msg: String) -> void:
	var f := FileAccess.open(LOG, FileAccess.READ_WRITE if FileAccess.file_exists(LOG) else FileAccess.WRITE)
	f.seek_end()
	f.store_line("%d %s" % [Time.get_ticks_msec(), msg])
	f.close()
	print(msg)


func _init():
	var api = load("res://addons/rpgmv2godot/api/rpgmv2godot.gd").new()
	_step("open project")
	var err: String = api.open_project(TestUtil.game_dir())
	if err != "":
		print("FAIL open: ", err)
		quit(1)
		return
	_step("open ok")

	# ---- audit ----------------------------------------------------------
	var a := RPGMVAssetAuditor.new()
	a.project = api.project
	a.progress.connect(func(stage: String, detail: String): _step("audit: " + stage + " " + detail))
	var rep: Dictionary = a.audit({})
	_step("audit done")
	print(a.to_text())
	if rep.total_files < 3000:
		print("FAIL too few files inventoried: ", rep.total_files)
		quit(1)
		return
	if rep.used_count < 500:
		print("FAIL used count too low: ", rep.used_count)
		quit(1)
		return
	if rep.missing.size() > 50:
		print("FAIL too many missing references: ", rep.missing.size())
		quit(1)
		return
	print("AUDIT OK: used=", rep.used_count, " unused=", rep.unused_count,
		" dups=", rep.dup_groups.size(), " missing=", rep.missing.size())

	# ---- bundle (Map001 only, no renders) ------------------------------
	_step("audit assertions ok")
	var b := RPGMVBundleBuilder.new()
	b.project = api.project
	var out_dir := "/home/z/my-project/rpgmv2godot/rpgmv_bundle"
	var path: String = b.build(out_dir, {"maps": [1], "render_pngs": false})
	_step("bundle done")
	for line in b.log_lines:
		print("bundle: ", line)
	if path == "":
		print("FAIL bundle build")
		quit(1)
		return

	# ---- bundle contents ------------------------------------------------
	var checks := {
		"project.godot": out_dir + "/project.godot",
		"data Map001": out_dir + "/data/Map001.json",
		"addons rpgmv2godot": out_dir + "/addons/rpgmv2godot/api/rpgmv2godot.gd",
		"addons better-terrain": out_dir + "/addons/better-terrain/BetterTerrain.gd",
		"tileset res": out_dir + "/godot_gen/tilesets/Outside.res",
		"tileset png": out_dir + "/godot_gen/tilesets/Outside.png",
		"map scene": "",
		"map tree": out_dir + "/godot_gen/map_tree.json",
		"transfers": out_dir + "/godot_gen/transfers.json",
		"audit.json": out_dir + "/godot_gen/audit.json",
		"README": out_dir + "/README.md",
	}
	# find the scene (name includes the map name)
	var da := DirAccess.open(out_dir + "/godot_gen/maps")
	if da != null:
		da.list_dir_begin()
		var nm := da.get_next()
		while nm != "":
			if nm.ends_with(".tscn"):
				checks["map scene"] = out_dir + "/godot_gen/maps/" + nm
			nm = da.get_next()
		da.list_dir_end()
	for label in checks:
		if not FileAccess.file_exists(checks[label]):
			print("FAIL bundle missing: ", label, " -> ", checks[label])
			quit(1)
			return
	print("bundle files OK")

	# ---- purged: an unused file must NOT be in the bundle -----------------
	var unused_example: String = rep.unused[0] if rep.unused.size() > 0 else ""
	if unused_example != "":
		if FileAccess.file_exists(out_dir.path_join(unused_example)):
			print("FAIL unused file copied into bundle: ", unused_example)
			quit(1)
			return
	# a used file MUST be in the bundle
	var used_example: String = rep.used.keys()[0]
	if not FileAccess.file_exists(out_dir.path_join(used_example)):
		print("FAIL used file not copied: ", used_example)
		quit(1)
		return
	print("purge verified: unused=", unused_example, " used=", used_example)

	# ---- scene references resolve inside the bundle layout ------------------
	var f := FileAccess.open(checks["map scene"], FileAccess.READ)
	var scene_txt := f.get_as_text()
	f.close()
	if not scene_txt.contains("res://godot_gen/tilesets/"):
		print("FAIL scene does not reference the staged tileset path")
		quit(1)
		return
	var idx := scene_txt.find("res://godot_gen/tilesets/")
	var rel := scene_txt.substr(idx).split('"')[0]
	if not FileAccess.file_exists(out_dir.path_join(rel.replace("res://", ""))):
		print("FAIL scene external resource missing in bundle: ", rel)
		quit(1)
		return
	print("scene external resource OK: ", rel)

	# ---- audit.json sanity -------------------------------------------------
	var fj := FileAccess.open(out_dir + "/godot_gen/audit.json", FileAccess.READ)
	var audit_json = JSON.parse_string(fj.get_as_text())
	fj.close()
	if audit_json == null or int(audit_json.get("total_files", 0)) < 3000:
		print("FAIL audit.json invalid")
		quit(1)
		return
	print("TEST-AUDIT OK (bundle: ", path, ")")
	quit(0)
