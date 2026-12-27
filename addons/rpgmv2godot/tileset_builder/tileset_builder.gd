@tool
class_name RPGMVTilesetBuilder
extends RefCounted
## Builds a Godot TileSet resource from one MV/MZ tileset record.
## Implemented in the next commit.

var project: RPGMVProject

func build(tileset_id: int, out_dir: String, options: Dictionary = {}) -> String:
	return ""
