@tool
class_name RPGMVTerrainPeering
extends RefCounted
## Shape -> Godot peering-bit correspondence for the autotile tables.
##
## Godot's terrain system selects tiles by matching per-tile peering bits
## (expected terrain on each side/corner). Reproducing RPG Maker's
## _addAutotile behaviour requires knowing, for every shape, which sides
## and corners the composed tile visually connects.
##
## FLOOR_SHAPE_CONNECTIONS: per floor shape (48), which of the tile's
## sides and corners visually connect, in
## (left, top, right, bottom, top_left, top_right, bottom_left,
## bottom_right) order. Solved from the FLOOR table constraints
## (shape 0 fully surrounded, shape 47 isolated, the 48 shapes yield the
## classic blob set) — taken from the rpgmaker2godot project's verified
## solver output.
## WALL_SHAPE_CONNECTIONS: 16 shapes; shape s borders exactly the sides
## cleared in its bitmask (1=left, 2=top, 4=right, 8=bottom).
## WATERFALL_SHAPE_CONNECTIONS: 4 shapes; left/right connections only.

const FLOOR_SHAPE_CONNECTIONS: Array = [
	[true, true, true, true, true, true, true, true],   # 0
	[true, true, true, true, false, true, true, true],  # 1
	[true, true, true, true, true, false, true, true],  # 2
	[true, true, true, true, false, false, true, true],  # 3
	[true, true, true, true, true, true, true, false],  # 4
	[true, true, true, true, false, true, true, false],  # 5
	[true, true, true, true, true, false, true, false],  # 6
	[true, true, true, true, false, false, true, false],  # 7
	[true, true, true, true, true, true, false, true],  # 8
	[true, true, true, true, false, true, false, true],  # 9
	[true, true, true, true, true, false, false, true],  # 10
	[true, true, true, true, false, false, false, true],  # 11
	[true, true, true, true, true, true, false, false],  # 12
	[true, true, true, true, false, true, false, false],  # 13
	[true, true, true, true, true, false, false, false],  # 14
	[true, true, true, true, false, false, false, false],  # 15
	[false, true, true, true, false, true, false, true],  # 16
	[false, true, true, true, false, false, false, true],  # 17
	[false, true, true, true, false, true, false, false],  # 18
	[false, true, true, true, false, false, false, false],  # 19
	[true, false, true, true, false, false, true, true],  # 20
	[true, false, true, true, false, false, true, false],  # 21
	[true, false, true, true, false, false, false, true],  # 22
	[true, false, true, true, false, false, false, false],  # 23
	[true, true, false, true, true, false, true, false],  # 24
	[true, true, false, true, true, false, false, false],  # 25
	[true, true, false, true, false, false, true, false],  # 26
	[true, true, false, true, false, false, false, false],  # 27
	[true, true, true, false, true, true, false, false],  # 28
	[true, true, true, false, false, true, false, false],  # 29
	[true, true, true, false, true, false, false, false],  # 30
	[true, true, true, false, false, false, false, false],  # 31
	[false, true, false, true, false, false, false, false],  # 32
	[true, false, true, false, false, false, false, false],  # 33
	[false, false, true, true, false, false, false, true],  # 34
	[false, false, true, true, false, false, false, false],  # 35
	[true, false, false, true, false, false, true, false],  # 36
	[true, false, false, true, false, false, false, false],  # 37
	[true, true, false, false, true, false, false, false],  # 38
	[true, true, false, false, false, false, false, false],  # 39
	[false, true, true, false, false, true, false, false],  # 40
	[false, true, true, false, false, false, false, false],  # 41
	[false, false, false, true, false, false, false, false],  # 42
	[false, false, true, false, false, false, false, false],  # 43
	[false, true, false, false, false, false, false, false],  # 44
	[true, false, false, false, false, false, false, false],  # 45
	[false, false, false, false, false, false, false, false],  # 46
	[false, false, false, false, false, false, false, false],  # 47
]


## Wall shape s connects exactly the sides NOT set in its bitmask
## (1=left, 2=top, 4=right, 8=bottom). Order matches FLOOR connections:
## (left, top, right, bottom, tl, tr, bl, br) with corners false (wall
## autotiles connect sides only).
static func wall_shape_connections() -> Array:
	var out: Array = []
	for shape in 16:
		var l := not bool(shape & 1)
		var t := not bool(shape & 2)
		var r := not bool(shape & 4)
		var b := not bool(shape & 8)
		out.append([l, t, r, b, false, false, false, false])
	return out


const WATERFALL_SHAPE_CONNECTIONS: Array = [
	[true, false, true, false, false, false, false, false],  # 0 both sides
	[false, false, true, false, false, false, false, false],  # 1 left edge exposed
	[true, false, false, false, false, false, false, false],  # 2 right edge exposed
	[false, false, false, false, false, false, false, false],  # 3 isolated
]


## (left, top, right, bottom, tl, tr, bl, br) connections of a shape
## for a table id: 0 = FLOOR, 1 = WALL, 2 = WATERFALL.
static func shape_connections(table_id: int, shape: int) -> Array:
	if table_id == 1:
		var wall := wall_shape_connections()
		return wall[shape] if shape < wall.size() else null
	elif table_id == 2:
		return WATERFALL_SHAPE_CONNECTIONS[shape] if shape < 4 else null
	return FLOOR_SHAPE_CONNECTIONS[shape] if shape < 48 else null


## Godot peering bits for a shape's connection list.
## Returns {TileSet peering constant: true} for connected sides/corners.
static func peering_bits(connections: Array) -> Dictionary:
	var bits := {}
	if connections[0]:  # left
		bits[TileSet.CellNeighbor.CELL_NEIGHBOR_LEFT_SIDE] = true
	if connections[1]:  # top
		bits[TileSet.CellNeighbor.CELL_NEIGHBOR_TOP_SIDE] = true
	if connections[2]:  # right
		bits[TileSet.CellNeighbor.CELL_NEIGHBOR_RIGHT_SIDE] = true
	if connections[3]:  # bottom
		bits[TileSet.CellNeighbor.CELL_NEIGHBOR_BOTTOM_SIDE] = true
	if connections[4]:  # top-left corner
		bits[TileSet.CellNeighbor.CELL_NEIGHBOR_TOP_LEFT_CORNER] = true
	if connections[5]:  # top-right
		bits[TileSet.CellNeighbor.CELL_NEIGHBOR_TOP_RIGHT_CORNER] = true
	if connections[6]:  # bottom-left
		bits[TileSet.CellNeighbor.CELL_NEIGHBOR_BOTTOM_LEFT_CORNER] = true
	if connections[7]:  # bottom-right
		bits[TileSet.CellNeighbor.CELL_NEIGHBOR_BOTTOM_RIGHT_CORNER] = true
	return bits
