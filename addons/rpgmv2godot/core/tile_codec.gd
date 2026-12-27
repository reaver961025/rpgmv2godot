@tool
class_name RPGMVTileCodec
extends RefCounted
## Tile ID codec and tile flags decoding for RPG Maker MV / MZ.
##
## RPG Maker encodes a whole tileset as one flat array of global tile IDs.
## The map layers store one tile ID per cell, and Tilesets.json keeps a
## parallel `flags` array indexed by the same global tile ID.
##
## TILE ID LAYOUT (rmmz_core.js / rpg_core.js, Tilemap.Renderer):
##   0        empty
##   1..2047   B, C, D, E, A5 sheets:
##     B = 0..255, C = 256..511, D = 512..767, E = 768..1023
##     (each is row * 16 + column on a 16x16 sheet)
##     A5 = 1536..2815 (row * 8 + column on a 8x16 sheet)
##   A1 = 2048..2815  (kind = (id - 2048) / 48, shape = id % 48)
##   A2 = 2816..4351
##   A3 = 4352..5887
##   A4 = 5888..8191
##   MAX = 8192
##
## FLAG BITS (Tilesets.json `flags`):
##   0x01 block down, 0x02 block left, 0x04 block right, 0x08 block up
##   (a SET bit means the direction is IMPASSABLE)
##   0x10 star (higher tile: drawn above characters)
##   0x20 ladder, 0x40 bush, 0x80 counter ("table" composition for A2)
##   0x100 damage floor
##   0xF000 terrain tag (high nibble)

const TILE_MAX := 8192
const TS := 48            ## MV/MZ tile size in pixels
const Q := 24             ## quadrant size

# --- tile id ranges -------------------------------------------------------
const TILE_ID_B := 0
const TILE_ID_C := 256
const TILE_ID_D := 512
const TILE_ID_E := 768
const TILE_ID_A5 := 1536
const TILE_ID_A1 := 2048
const TILE_ID_A2 := 2816
const TILE_ID_A3 := 4352
const TILE_ID_A4 := 5888

# --- flag bits ------------------------------------------------------------
const FLAG_BLOCK_DOWN := 0x0001
const FLAG_BLOCK_LEFT := 0x0002
const FLAG_BLOCK_RIGHT := 0x0004
const FLAG_BLOCK_UP := 0x0008
const FLAG_STAR := 0x0010
const FLAG_LADDER := 0x0020
const FLAG_BUSH := 0x0040
const FLAG_COUNTER := 0x0080
const FLAG_DAMAGE := 0x0100
const FLAG_TERRAIN_TAG := 0xF000

## Sheet name index for `tilesetNames`: 0-4 = A1..A5, 5-8 = B..E.
const SHEET_INDEX_A1 := 0
const SHEET_INDEX_A2 := 1
const SHEET_INDEX_A3 := 2
const SHEET_INDEX_A4 := 3
const SHEET_INDEX_A5 := 4
const SHEET_INDEX_B := 5
const SHEET_INDEX_C := 6
const SHEET_INDEX_D := 7
const SHEET_INDEX_E := 8


## Return true when [code]tile_id[/code] is an autotile of the A sheets (2048..8191).
static func is_autotile(tile_id: int) -> bool:
	return tile_id >= TILE_ID_A1 and tile_id < TILE_MAX


## Is this an A1 water/waterfall autotile? (Tilemap.isWaterTile family)
static func is_a1(tile_id: int) -> bool:
	return tile_id >= TILE_ID_A1 and tile_id < TILE_ID_A2


static func is_a2(tile_id: int) -> bool:
	return tile_id >= TILE_ID_A2 and tile_id < TILE_ID_A3


## A3 or A4: casts the auto shadow on tiles below (Tilemap.isShadowingTile).
static func is_shadowing(tile_id: int) -> bool:
	return tile_id >= TILE_ID_A3 and tile_id < TILE_MAX  # 4352..8191


static func is_a5(tile_id: int) -> bool:
	return tile_id >= TILE_ID_A5 and tile_id < TILE_ID_A1


## Plain B-E tile.
static func is_upper(tile_id: int) -> bool:
	return tile_id > 0 and tile_id < 256 * 4  # 1..1023 (B..E blocks)


## Waterfall autotile: odd A1 kind >= 5 (Tilemap.isWaterfallTile).
static func is_waterfall(tile_id: int) -> bool:
	if not is_a1(tile_id):
		return false
	var kind := (tile_id - TILE_ID_A1) / 48
	return kind >= 5 and kind % 2 == 1


## Kind index (0..127) and shape (0..47) of an autotile id.
static func kind_and_shape(tile_id: int) -> Vector2i:
	var k := tile_id - TILE_ID_A1
	if k < 0:
		return Vector2i(-1, -1)
	return Vector2i(k / 48, k % 48)


## Sheet slot (tilesetNames index) that a tile id draws from.
## Returns -1 when the tile id has no sheet (0 or out of range).
static func sheet_index(tile_id: int) -> int:
	if tile_id <= 0 or tile_id >= TILE_MAX:
		return -1
	if tile_id < TILE_ID_A1:
		if tile_id >= TILE_ID_A5:  # A5 1536..2047
			return SHEET_INDEX_A5
		match tile_id / 256:
			0: return SHEET_INDEX_B
			1: return SHEET_INDEX_C
			2: return SHEET_INDEX_D
			3: return SHEET_INDEX_E
		return -1
	if tile_id < TILE_ID_A2:
		return SHEET_INDEX_A1
	if tile_id < TILE_ID_A3:
		return SHEET_INDEX_A2
	if tile_id < TILE_ID_A4:
		return SHEET_INDEX_A3
	return SHEET_INDEX_A4


## Pixels of a plain (B-E, A5) tile inside its sheet: (sx, sy) of a 48x48 cell.
static func plain_tile_origin(tile_id: int) -> Vector2i:
	if is_a5(tile_id):
		var i := tile_id - TILE_ID_A5
		return Vector2i((i % 8) * TS, (i / 8) * TS)
	# B-E: sx from column + the 8-tile horizontal split of the 16-col sheet
	var sx := ((tile_id / 128) % 2 * 8 + tile_id % 8) * TS
	var sy := ((tile_id % 256) / 8 % 16) * TS
	return Vector2i(sx, sy)


## Decode the flags word of a tile into a Dictionary:
## {block_down, block_left, block_right, block_up, star, ladder, bush,
##  counter, damage_floor, terrain_tag}
static func decode_flags(flags: int) -> Dictionary:
	return {
		"block_down": bool(flags & FLAG_BLOCK_DOWN),
		"block_left": bool(flags & FLAG_BLOCK_LEFT),
		"block_right": bool(flags & FLAG_BLOCK_RIGHT),
		"block_up": bool(flags & FLAG_BLOCK_UP),
		"star": bool(flags & FLAG_STAR),
		"ladder": bool(flags & FLAG_LADDER),
		"bush": bool(flags & FLAG_BUSH),
		"counter": bool(flags & FLAG_COUNTER),
		"damage_floor": bool(flags & FLAG_DAMAGE),
		"terrain_tag": (flags & FLAG_TERRAIN_TAG) >> 12,
	}


## 4-direction passage as a bitmask of BLOCKED directions (bit per engine).
static func blocked_dirs(flags: int) -> int:
	return flags & 0x0F


## Fully walkable (all four directions open)?
static func is_walkable(flags: int) -> bool:
	return (flags & 0x0F) == 0
