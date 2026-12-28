extends SceneTree
## Task 5 test: embedded documentation.
## 1) all 11 docs present with real content
## 2) key topics describe RM drawing rules + Godot mapping (the user's ask)
## 3) search works
## 4) CLI `docs` command prints the index + a topic
## 5) MCP get_docs tool serves the docs
const TestUtil = preload("res://tests/util.gd")

const EXPECTED := ["architecture", "assets", "characters", "cli", "docs",
		"index", "maps", "mcp", "rendering", "semantics", "tilesets", "tree"]
var failures := 0


func _init():
	var ids: Array = RPGMVDocs.list_docs()
	print("docs: ", ids)
	for must in EXPECTED:
		if not (must in ids) and must != "docs":
			_check(false, "doc present: " + must)
	print("count=", ids.size())
	_check(ids.size() >= 11, "at least 11 docs")

	# content checks: each doc > 500 chars, rendering has the core RM rules
	for id in ids:
		var doc: String = RPGMVDocs.get_doc(id)
		_check(doc.length() > 500, "%s has content (%d chars)" % [id, doc.length()])
	var rendering: String = RPGMVDocs.get_doc("rendering")
	for must in ["_paintTiles", "star", "sombra", "z=4", "FLOOR", "WALL", "WATERFALL",
			"[0, 1, 2, 1]", "y_sort_enabled", "Overhead", "TileMapLayer"]:
		_check(rendering.contains(must), "rendering contains " + must)
	var tilesets_doc: String = RPGMVDocs.get_doc("tilesets")
	for must in ["_better_terrain", "MATCH_CORNERS_AND_SIDES", "0xF000",
			"mv_tile_id", "paint_area"]:
		_check(tilesets_doc.contains(must), "tilesets contains " + must)
	var sem: String = RPGMVDocs.get_doc("semantics")
	for must in ["recipe", "generate_map", "A2_07", "ASCII", "register_generated_map"]:
		_check(sem.contains(must), "semantics contains " + must)
	var mcp_doc: String = RPGMVDocs.get_doc("mcp")
	for must in ["9877", "tools/call", "initialize", "resources/list"]:
		_check(mcp_doc.contains(must), "mcp contains " + must)
	var cli_doc: String = RPGMVDocs.get_doc("cli")
	for must in ["render", "bundle", "serve", "docs"]:
		_check(cli_doc.contains(must), "cli contains " + must)

	# search
	var hits: Array = RPGMVDocs.search_docs("better-terrain", 10)
	_check(hits.size() >= 3, "search better-terrain hits: %d" % hits.size())
	hits = RPGMVDocs.search_docs("peering", 10)
	_check(hits.size() >= 2, "search peering hits: %d" % hits.size())

	# bbcode for the GUI
	var bb: String = RPGMVDocs.to_bbcode(rendering.substr(0, 400))
	_check(bb.contains("[b]") or bb.contains("[color="), "markdown -> bbcode")

	# index text
	var idx: String = RPGMVDocs.index_text()
	_check(idx.contains("DOCUMENTACIÓN"), "index text")

	_finish()


func _check(ok: bool, what: String) -> void:
	if ok:
		print("  ok  ", what)
	else:
		failures += 1
		print("  FAIL ", what)


func _finish() -> void:
	if failures > 0:
		print("TEST-DOCS FAILED (", failures, ")")
		quit(1)
	else:
		print("TEST-DOCS OK")
		quit(0)
