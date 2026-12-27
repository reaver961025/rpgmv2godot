@tool
class_name RPGMVTables
extends RefCounted
## Autotile shape tables from RPG Maker MV/MZ core (rpg_core.js /
## rmmz_core.js), verbatim. One shape = four 24x24 quarter coordinates
## in (top-left, top-right, bottom-left, bottom-right) order.

# FLOOR_AUTOTILE_TABLE — 48 shapes, used by A1 water, A2 floors and A4 wall tops.
const FLOOR := [
	[[2,4],[1,4],[2,3],[1,3]],[[2,0],[1,4],[2,3],[1,3]],
	[[2,4],[3,0],[2,3],[1,3]],[[2,0],[3,0],[2,3],[1,3]],
	[[2,4],[1,4],[2,3],[3,1]],[[2,0],[1,4],[2,3],[3,1]],
	[[2,4],[3,0],[2,3],[3,1]],[[2,0],[3,0],[2,3],[3,1]],
	[[2,4],[1,4],[2,1],[1,3]],[[2,0],[1,4],[2,1],[1,3]],
	[[2,4],[3,0],[2,1],[1,3]],[[2,0],[3,0],[2,1],[1,3]],
	[[2,4],[1,4],[2,1],[3,1]],[[2,0],[1,4],[2,1],[3,1]],
	[[2,4],[3,0],[2,1],[3,1]],[[2,0],[3,0],[2,1],[3,1]],
	[[0,4],[1,4],[0,3],[1,3]],[[0,4],[3,0],[0,3],[1,3]],
	[[0,4],[1,4],[0,3],[3,1]],[[0,4],[3,0],[0,3],[3,1]],
	[[2,2],[1,2],[2,3],[1,3]],[[2,2],[1,2],[2,3],[3,1]],
	[[2,2],[1,2],[2,1],[1,3]],[[2,2],[1,2],[2,1],[3,1]],
	[[2,4],[3,4],[2,3],[3,3]],[[2,4],[3,4],[2,1],[3,3]],
	[[2,0],[3,4],[2,3],[3,3]],[[2,0],[3,4],[2,1],[3,3]],
	[[2,4],[1,4],[2,5],[1,5]],[[2,0],[1,4],[2,5],[1,5]],
	[[2,4],[3,0],[2,5],[1,5]],[[2,0],[3,0],[2,5],[1,5]],
	[[0,4],[3,4],[0,3],[3,3]],[[2,2],[1,2],[2,5],[1,5]],
	[[0,2],[1,2],[0,3],[1,3]],[[0,2],[1,2],[0,3],[3,1]],
	[[2,2],[3,2],[2,3],[3,3]],[[2,2],[3,2],[2,1],[3,3]],
	[[2,4],[3,4],[2,5],[3,5]],[[2,0],[3,4],[2,5],[3,5]],
	[[0,4],[1,4],[0,5],[1,5]],[[0,4],[3,0],[0,5],[1,5]],
	[[0,2],[3,2],[0,3],[3,3]],[[0,2],[1,2],[0,5],[1,5]],
	[[0,4],[3,4],[0,5],[3,5]],[[2,2],[3,2],[2,5],[3,5]],
	[[0,2],[3,2],[0,5],[3,5]],[[0,0],[1,0],[0,1],[1,1]],
]

# WALL_AUTOTILE_TABLE — 16 shapes, A3 roofs/walls and A4 wall sides.
const WALL := [
	[[2,2],[1,2],[2,1],[1,1]],[[0,2],[1,2],[0,1],[1,1]],
	[[2,0],[1,0],[2,1],[1,1]],[[0,0],[1,0],[0,1],[1,1]],
	[[2,2],[3,2],[2,1],[3,1]],[[0,2],[3,2],[0,1],[3,1]],
	[[2,0],[3,0],[2,1],[3,1]],[[0,0],[3,0],[0,1],[3,1]],
	[[2,2],[1,2],[2,3],[1,3]],[[0,2],[1,2],[0,3],[1,3]],
	[[2,0],[1,0],[2,3],[1,3]],[[0,0],[1,0],[0,3],[1,3]],
	[[2,2],[3,2],[2,3],[3,3]],[[0,2],[3,2],[0,3],[3,3]],
	[[2,0],[3,0],[2,3],[3,3]],[[0,0],[3,0],[0,3],[3,3]],
]

# WATERFALL_AUTOTILE_TABLE — 4 shapes (left/right connections only).
const WATERFALL := [
	[[2,0],[1,0],[2,1],[1,1]],[[0,0],[1,0],[0,1],[1,1]],
	[[2,0],[3,0],[2,1],[3,1]],[[0,0],[3,0],[0,1],[3,1]],
]

# Water surface animation: [0, 1, 2, 1] over 4 ticks (Tilemap animationFrame).
const WATER_FRAMES := [0, 1, 2, 1]


## Source block rect (bx, by in QUARTER units) + which table applies,
## for a given autotile kind and animation frame. Mirrors
## Tilemap.Renderer._addAutotile. Returns Vector3(bx, by, table_id) where
## table_id: 0 = FLOOR, 1 = WALL, 2 = WATERFALL; or Vector3(-1,-1,-1).
static func autotile_block(kind: int, shape: int, frame: int) -> Vector3i:
	var tx: int = kind % 8
	var ty: int = kind / 8
	var wsi: int = WATER_FRAMES[frame % 4]
	if kind < 16:  # ---- A1
		if kind < 4:
			var bx0: int = (wsi * 2 if kind < 2 else 6)
			var by0: int = (0 if kind % 2 == 0 else 3)
			return Vector3i(bx0, by0, 0)
		var bx: int = (tx / 4) * 8
		var by: int = ty * 6 + ((tx / 2) % 2) * 3
		if kind % 2 == 0:  # animated water
			return Vector3i(bx + wsi * 2, by, 0)
		# waterfall: right column of the block, frames stacked vertically
		return Vector3i(bx + 6, by + (frame % 3), 2)
	if kind < 48:  # ---- A2 (floors)
		return Vector3i(tx * 2, (ty - 2) * 3, 0)
	if kind < 80:  # ---- A3 (roofs/walls)
		return Vector3i(tx * 2, (ty - 6) * 2, 1)
	# ---- A4 (interior walls): odd rows are wall sides (wall table)
	var by2: int = int((ty - 10) * 2.5 + (0.5 if ty % 2 == 1 else 0.0))
	return Vector3i(tx * 2, by2, 1 if ty % 2 == 1 else 0)


## Table (FLOOR/WALL/WATERFALL) for a kind.
static func table_for_kind(kind: int) -> Array:
	if kind < 16:
		return WATERFALL if (kind >= 5 and kind % 2 == 1) else FLOOR
	if kind < 48:
		return FLOOR
	if kind < 80:
		return WALL
	return FLOOR  # A4 handled per-row by autotile_block; tops are floor


## Which sheet slot an autotile kind reads from (A1..A4).
static func sheet_for_kind(kind: int) -> int:
	if kind < 16:
		return 0  # A1
	if kind < 48:
		return 1  # A2
	if kind < 80:
		return 2  # A3
	return 3      # A4


## A2 "counter"/table flag: the bottom half of the tile is composed from
## quarter row 3 with its bottom mirrored from the top (engine
## _drawAutotile isTable branch). Returns true for table tiles.
static func is_table_shape(shape: int, flags: int) -> bool:
	return false  # replaced by RPGMVTileCodec.FLAG_COUNTER checks
