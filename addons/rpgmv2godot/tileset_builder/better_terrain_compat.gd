@tool
class_name RPGMVBetterTerrainCompat
extends RefCounted
## Integration layer between our generated TileSets and the vendored
## [b]better-terrain[/b] addon (addons/better-terrain, by Portponky,
## public domain — LICENSE.md inside the folder).
##
## RPGMVTilesetBuilder already writes better-terrain metadata into every
## generated TileSet, mirroring the Godot-native terrain configuration:
##
##   TileSet meta  `_better_terrain` = {
##       terrains:   [ [name, color, TerrainType.MATCH_TILES, [], {}], ... ],
##       decoration: ["Decoration", Color, TerrainType.DECORATION, [], {icon}],
##       version:    "0.2"
##   }
##   TileData meta `_better_terrain` = { type: <terrain index>,
##       <peering cell>: [<terrain index>] for each connected side/corner }
##
## MATCH_TILES on square tilesets accepts all 8 peering cells (4 sides +
## 4 corners — `TileSet.CellNeighbor` values 0,3,4,7,8,11,12,15), which is
## exactly what our native MATCH_CORNERS_AND_SIDES / MATCH_SIDES terrains
## encode. So both terrain systems select the same tile for a given
## neighborhood, and either can be used to paint or repair maps.
##
## This module instantiates the real vendored BetterTerrain node and:
##   * verifies a generated TileSet against the actual plugin code,
##   * exposes programmatic painting (paint_area / erase_area) with the
##     solver update, by terrain name ("A2_07", "A3_12", ...),
##   * repairs TileSets with stale metadata (regenerate or clear invalid
##     peering keys via the plugin's own routine).
##
## The vendored plugin is registered as the `BetterTerrain` autoload by
## plugin.gd when the RPGMV2Godot addon is enabled (and by better-terrain's
## own editor plugin otherwise); `bt()` falls back to a detached instance
## so headless CLI/MCP runs work without any autoload.

const BT_SCRIPT := "res://addons/better-terrain/BetterTerrain.gd"
const BT_ICONS := "res://addons/better-terrain/icons"

static var _bt_instance: Node


## The vendored BetterTerrain instance: the autoload when present, else a
## detached copy (still fully functional; it only needs add_child for its
## cache watchers, which works detached).
static func bt() -> Node:
        if Engine.has_singleton("BetterTerrain"):
                return Engine.get_singleton("BetterTerrain")
        if not _bt_instance:
                if not ResourceLoader.exists(BT_SCRIPT):
                        push_warning("rpgmv2godot: better-terrain addon not found at " + BT_SCRIPT)
                        return null
                _bt_instance = load(BT_SCRIPT).new()
        return _bt_instance


static func free_instance() -> void:
        if _bt_instance != null:
                _bt_instance.queue_free()
                _bt_instance = null


# ------------------------------------------------------------------ verify

## Verify a generated TileSet against the real plugin expectations.
## Returns {ok: bool, problems: [String], terrains: int, tiles_with_bt: int,
## invalid_peering: bool, version: String}.
static func verify_tileset(ts: TileSet) -> Dictionary:
        var report := {
                "ok": true, "problems": [], "terrains": 0, "tiles_with_bt": 0,
                "invalid_peering": false, "version": "",
        }
        if ts == null:
                report.problems.append("TileSet is null")
                report.ok = false
                return report
        if not ts.has_meta("_better_terrain"):
                report.problems.append("TileSet has no _better_terrain meta")
                report.ok = false
                return report
        var meta: Dictionary = ts.get_meta("_better_terrain")
        report.version = str(meta.get("version", ""))
        if report.version == "":
                report.problems.append("meta has no version (pre-0.2 format)")
                report.ok = false
        report.terrains = meta.get("terrains", []).size()
        if report.terrains == 0:
                report.problems.append("no terrains in meta")
                report.ok = false

        var b := bt()
        if b == null:
                report.problems.append("better-terrain addon missing")
                report.ok = false
                return report
        if not meta.get("decoration", []).is_empty() \
                        and str(meta["decoration"][4].get("path", "")).begins_with(BT_ICONS):
                pass  # decoration icon points into the vendored addon: ok
        else:
                report.problems.append("decoration icon does not point to the vendored addon")
                report.ok = false

        # every terrain entry must be [name, color, type, categories, icon]
        for t in meta.get("terrains", []):
                if t.size() != 5:
                        report.problems.append("terrain entry size %d != 5" % t.size())
                        report.ok = false

        # the plugin's own validity check (peering keys valid for the terrain type)
        if b.has_method("_has_invalid_peering_types"):
                if b._has_invalid_peering_types(ts):
                        report.invalid_peering = true
                        report.problems.append("invalid peering types (plugin would clear them)")
                        report.ok = false

        # per-tile meta sanity over atlas source 0
        var src := ts.get_source(0) as TileSetAtlasSource
        if src == null:
                report.problems.append("atlas source 0 missing")
                report.ok = false
                return report
        var valid_bits := [0, 3, 4, 7, 8, 11, 12, 15]
        for i in src.get_tiles_count():
                var coord: Vector2i = src.get_tile_id(i)
                var td := src.get_tile_data(coord, 0)
                if td == null or not td.has_meta("_better_terrain"):
                        continue
                report.tiles_with_bt += 1
                var tm: Dictionary = td.get_meta("_better_terrain")
                var ttype: int = int(tm.get("type", -99))
                if ttype < -3 or ttype >= report.terrains:
                        report.problems.append("tile %s meta type %d out of range" % [coord, ttype])
                        report.ok = false
                for key in tm.keys():
                        if key is int and not (key in valid_bits):
                                report.problems.append("tile %s peering key %d not a square peering cell" % [coord, key])
                                report.ok = false
        return report


## Regenerate the better-terrain metadata of a TileSet produced by an older
## RPGMVTilesetBuilder by replaying the plugin's upgrade routine
## (_update_terrain_data) and clearing invalid peering keys.
## Returns [code]""[/code] when ok, else a problem description.
static func repair_tileset(ts: TileSet) -> String:
        var b := bt()
        if b == null:
                return "better-terrain addon missing"
        if b.has_method("_update_terrain_data"):
                b._update_terrain_data(ts)
        if b.has_method("_clear_invalid_peering_types"):
                b._clear_invalid_peering_types(ts)
        return ""


# ------------------------------------------------------------------ painting

## Terrain index for a terrain name ("A2_07") in the TileSet's BT meta.
static func terrain_index(ts: TileSet, terrain_name: String) -> int:
        if ts == null or not ts.has_meta("_better_terrain"):
                return -1
        var terrains: Array = ts.get_meta("_better_terrain").get("terrains", [])
        for i in terrains.size():
                if str(terrains[i][0]) == terrain_name:
                        return i
        return -1


## Paint [code]area[/code] with the terrain [code]terrain_name[/code] using the
## real plugin (set_cells + solver update). Returns "" when ok.
static func paint_area(tm: TileMapLayer, terrain_name: String, area: Rect2i,
                erase_first: bool = true) -> String:
        var b := bt()
        if b == null:
                return "better-terrain addon missing"
        if tm == null or tm.tile_set == null:
                return "TileMapLayer/tile_set missing"
        var idx := terrain_index(tm.tile_set, terrain_name)
        if idx < 0:
                return "terrain '%s' not found in TileSet" % terrain_name
        var coords: Array = []
        for y in range(area.position.y, area.end.y):
                for x in range(area.position.x, area.end.x):
                        coords.append(Vector2i(x, y))
        if erase_first:
                for c in coords:
                        tm.erase_cell(c)
        if not b.set_cells(tm, coords, idx):
                return "BetterTerrain.set_cells failed (empty terrain cache?)"
        b.update_terrain_area(tm, area, true)
        return ""


## Erase an area and re-solve its surroundings.
static func erase_area(tm: TileMapLayer, area: Rect2i) -> void:
        var b := bt()
        if b == null:
                return
        for y in range(area.position.y, area.end.y):
                for x in range(area.position.x, area.end.x):
                        tm.erase_cell(Vector2i(x, y))
        b.update_terrain_area(tm, area, true)


# ------------------------------------------------------------------ helpers

## All shapes (of a table: 0 FLOOR, 1 WALL, 2 WATERFALL) whose connection
## signature is compatible with [code]sig[/code] — (left, top, right,
## bottom, tl, tr, bl, br). FLOOR autotiles connect on all 8 neighbors;
## WALL autotiles only on the 4 sides (corners are ignored); WATERFALL only
## connects left/right. The BT/MATCH_TILES solver may legitimately pick any
## of the returned shapes for a cell with that neighborhood.
static func shapes_for_signature(table_id: int, sig: Array) -> Array:
        var out: Array = []
        var count := 48 if table_id == 0 else (16 if table_id == 1 else 4)
        for shape in count:
                var conns: Array = RPGMVTerrainPeering.shape_connections(table_id, shape)
                var is_match := true
                for i in sig_relevant_cols(table_id):
                        if bool(sig[i]) != bool(conns[i]):
                                is_match = false
                                break
                if is_match:
                        out.append(shape)
        return out


## Which of the 8 signature columns matter for each autotile table.
static func sig_relevant_cols(table_id: int) -> Array:
        match table_id:
                0: return [0, 1, 2, 3, 4, 5, 6, 7]   # FLOOR: sides + corners
                1: return [0, 1, 2, 3]                 # WALL: sides only
                2: return [0, 2]                        # WATERFALL: left/right
        return []


## 8-connection signature of cell (x, y) given a membership Dictionary
## {Vector2i: true} of the painted region (any same-terrain region).
## Sides: neighbor cell in region. Corners: RPG Maker model — diagonal AND
## both adjacent side neighbors in region (a corner only connects when the
## three cells touching that corner are all the same terrain).
static func region_signature(region: Dictionary, x: int, y: int) -> Array:
        var l: bool = region.get(Vector2i(x - 1, y), false)
        var t: bool = region.get(Vector2i(x, y - 1), false)
        var r: bool = region.get(Vector2i(x + 1, y), false)
        var b: bool = region.get(Vector2i(x, y + 1), false)
        var tl: bool = l and t and region.get(Vector2i(x - 1, y - 1), false)
        var tr: bool = r and t and region.get(Vector2i(x + 1, y - 1), false)
        var bl: bool = l and b and region.get(Vector2i(x - 1, y + 1), false)
        var br: bool = r and b and region.get(Vector2i(x + 1, y + 1), false)
        return [l, t, r, b, tl, tr, bl, br]
