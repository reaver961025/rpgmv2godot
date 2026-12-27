@tool
class_name RPGMVMapSceneBuilder
extends RefCounted
## Builds a TileMapLayer-based scene (.tscn) for one MV/MZ map.
## Implemented in the next commit.

var project: RPGMVProject

func build(map_id: int, out_dir: String, options: Dictionary = {}) -> String:
	return ""
