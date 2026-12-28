@tool
class_name RPGMVTilesetBuilder
extends RefCounted
## Builds a Godot 4 TileSet resource from one RPG Maker MV/MZ tileset.
##
## Pipeline (mirrors rpgmaker2godot's "unfolded atlas" approach, in
## GDScript, plus better-terrain compatibility):
##
##   1. ATLAS: every (kind, shape) autotile composition is pre-composed
##      into its own 48x48 tile ("unfolding"), so Godot needs no custom
##      renderer. Plain sheets (A5, B-E) are copied as-is. One PNG with
##      48 tiles per row; sources stacked as:
##          rows of A1 kinds 0..15, A2 0..31, A3 0..31, A4 0..47,
##          A5 plain (128), B/C/D/E plain (256 each).
##   2. TERRAINS: one Godot terrain set per autotile kind with peering
##      bits from RPGMVTerrainPeering; MATCH_CORNERS_AND_SIDES for floor
##      groups, MATCH_SIDES for wall/waterfall groups.
##   3. BETTER-TERRAIN metadata (`_better_terrain` TileSet meta +
##      TileData meta {type, peering ints}) is emitted when
##      options.better_terrain - the plugin can then paint/repair maps.
##   4. COLLISION: MV passage bits -> collision polygons (full square
##      when all 4 blocked; 12px strips per blocked direction otherwise).
##   5. NAVIGATION: navigation polygon points on walkable tiles.
##   6. CUSTOM DATA: passage:int (flags & 0xF), mv_flags:int,
##      terrain_tag:int, mv_tile_id:int (round-trip to MV ids),
##      sheet:String, kind:int, shape:int.

const TS := 48
const PACK_COLS := 48            # tiles per atlas row

# options keys: better_terrain, collisions, navigation, terrains
var project: RPGMVProject
var log_lines: PackedStringArray = []


## Build the TileSet for [code]tileset_id[/code]; writes
## <out>/<name>.png + <out>/<name>.tres. Returns the .tres path or "".
func build(tileset_id: int, out_dir: String, options: Dictionary = {}) -> String:
        var tileset := project.get_tileset(tileset_id)
        if tileset.is_empty():
                push_warning("rpgmv2godot: tileset %d not found" % tileset_id)
                return ""
        var names: Array = tileset.get("tilesetNames", [])
        var flags: Array = tileset.get("flags", [])
        var sheets := _load_sheets(names)
        var usable := false
        for s in sheets:
                if s != null:
                        usable = true
                        break
        if not usable:
                log_lines.append("no usable sheets in tileset %d" % tileset_id)
                return ""

        var use_bt: bool = options.get("better_terrain", true)
        var use_collisions: bool = options.get("collisions", true)
        var use_navigation: bool = options.get("navigation", true)
        var use_terrains: bool = options.get("terrains", true)

        # ---- 1. plan + render the atlas ---------------------------------------
        var plan := _plan_atlas(names, sheets, flags)
        var atlas := _render_atlas(plan)
        var base_name := _sanitize(str(tileset.get("name", "Tileset%d" % tileset_id)))
        var png_path := out_dir.path_join(base_name + ".png")
        var tres_path := out_dir.path_join(base_name + ".tres")
        DirAccess.make_dir_recursive_absolute(out_dir)
        var err := atlas.save_png(png_path)
        if err != OK:
                push_warning("rpgmv2godot: atlas save failed: %s (%d)" % [png_path, err])
                return ""

        # ---- 2. build the TileSet resource ------------------------------------
        var ts := TileSet.new()
        ts.tile_size = Vector2i(TS, TS)
        ts.tile_shape = TileSet.TILE_SHAPE_SQUARE

        _define_custom_data(ts)
        if use_collisions:
                ts.add_physics_layer()
        if use_navigation:
                ts.add_navigation_layer()

        var src := TileSetAtlasSource.new()
        var tex := ImageTexture.create_from_image(atlas)
        src.texture = tex
        src.texture_region_size = Vector2i(TS, TS)
        # attach the source FIRST: TileData.set_custom_data needs the owning
        # TileSet to resolve the custom data layer indices.
        ts.add_source(src, 0)

        var terrain_of_group := {}
        if use_terrains:
                terrain_of_group = _define_terrains(ts, plan)

        var bt_terrains: Array = []
        if use_bt:
                bt_terrains = _bt_terrain_list(plan)

        for entry in plan["entries"]:
                _add_atlas_tile(src, entry, flags, terrain_of_group, use_bt,
                        use_collisions, use_navigation)

        _add_animations(src, plan)

        if use_bt:
                _apply_bt_meta(ts, bt_terrains)

        # Binary resource: far cheaper to serialize than .tres text for
        # thousands of TileData (terrain + collision) entries.
        var res_path := out_dir.path_join(base_name + ".res")
        if options.get("text_resource", false):
                res_path = tres_path
        var save_err := ResourceSaver.save(ts, res_path)
        if save_err != OK:
                push_warning("rpgmv2godot: TileSet save failed (%d)" % save_err)
                return ""
        log_lines.append("tileset %s: %d tiles, terrains=%d" % [
                base_name, plan["entries"].size(), terrain_of_group.size()])
        return res_path


# ---------------------------------------------------------------- atlas plan

## One planned atlas tile. Autotile entries carry quarter rects
## (already resolved for their shape/frame); plain entries carry the
## source rect in their sheet.
class _AtlasEntry:
        var kind := -1
        var shape := -1
        var frame := -1
        var is_autotile := true
        var is_real_tile := true
        var table_id := 0
        var sheet: Image
        var quarters: Array = []
        var src_rect := Rect2i()
        var atlas := Vector2i.ZERO
        var mv_tile_id := 0
        var sheet_name := ""


func _plan_atlas(names: Array, sheets: Array, flags: Array = []) -> Dictionary:
        var entries: Array = []
        var row := 0

        # ---- autotile groups (A1..A4). Animated kinds reserve 3 consecutive
        # HORIZONTAL cells (frame 0,1,2) so TileData.animation_frames works;
        # only the frame-0 cell becomes a real tile (the others are the
        # animation sequence, as TileSetAtlasSource requires).
        # Kind numbering is GLOBAL (A1: 0..15, A2: 16..47, A3: 48..79,
        # A4: 80..127) matching the MV tile id layout.
        var groups := [
                {"sheet": 0, "kind_lo": 0, "kind_hi": 16, "label": "A1"},
                {"sheet": 1, "kind_lo": 16, "kind_hi": 48, "label": "A2"},
                {"sheet": 2, "kind_lo": 48, "kind_hi": 80, "label": "A3"},
                {"sheet": 3, "kind_lo": 80, "kind_hi": 128, "label": "A4"},
        ]
        for g in groups:
                var sheet: Image = sheets[g["sheet"]] if g["sheet"] < sheets.size() else null
                if sheet == null:
                        continue
                for kind in range(g["kind_lo"], g["kind_hi"]):
                        var table_id := _table_id_for_kind(kind)
                        var table: Array = _table_for_id(table_id)
                        var shapes := table.size()
                        var frames := _frames_for_kind(kind)
                        if frames.size() > 1:
                                for shape in shapes:
                                        var base_x := row % PACK_COLS
                                        var base_y := row / PACK_COLS
                                        # ensure 3 cells fit in the row; wrap if not
                                        if base_x + 3 > PACK_COLS:
                                                row += PACK_COLS - base_x
                                                base_x = 0
                                                base_y += 1
                                        for frame in frames:
                                                var e := _AtlasEntry.new()
                                                e.kind = kind
                                                e.shape = shape
                                                e.frame = frame
                                                e.is_autotile = true
                                                e.table_id = table_id
                                                e.sheet = sheet
                                                e.sheet_name = str(names[g["sheet"]])
                                                e.mv_tile_id = RPGMVTileCodec.TILE_ID_A1 + kind * 48 + shape
                                                e.quarters = _quarters_for(kind, shape, frame, table, flags)
                                                e.atlas = Vector2i(base_x + frame, base_y)
                                                # only frame 0 is a real tile; frames 1,2 are
                                                # painted into the atlas but not created as tiles
                                                e.is_real_tile = frame == 0
                                                entries.append(e)
                                        row += 3
                        else:
                                for shape in shapes:
                                        var e := _AtlasEntry.new()
                                        e.kind = kind
                                        e.shape = shape
                                        e.frame = 0
                                        e.is_autotile = true
                                        e.table_id = table_id
                                        e.sheet = sheet
                                        e.sheet_name = str(names[g["sheet"]])
                                        e.mv_tile_id = RPGMVTileCodec.TILE_ID_A1 + kind * 48 + shape
                                        e.quarters = _quarters_for(kind, shape, 0, table, flags)
                                        e.atlas = Vector2i(row % PACK_COLS, row / PACK_COLS)
                                        e.is_real_tile = true
                                        entries.append(e)
                                        row += 1

        # ---- A5 plain tiles (sheet index 4, 8x16 = 128 tiles)
        if sheets.size() > 4 and sheets[4] != null:
                var sheet: Image = sheets[4]
                for i in 128:
                        var e := _AtlasEntry.new()
                        e.is_autotile = false
                        e.sheet = sheet
                        e.sheet_name = str(names[4])
                        e.mv_tile_id = RPGMVTileCodec.TILE_ID_A5 + i
                        e.src_rect = Rect2i((i % 8) * TS, (i / 8) * TS, TS, TS)
                        e.atlas = Vector2i(row % PACK_COLS, row / PACK_COLS)
                        entries.append(e)
                        row += 1

        # ---- B-E plain tiles (sheet indices 5..8, 16x16 = 256 tiles each)
        for s in range(5, min(sheets.size(), 9)):
                var sheet: Image = sheets[s]
                if sheet == null:
                        continue
                for i in 256:
                        var e := _AtlasEntry.new()
                        e.is_autotile = false
                        e.sheet = sheet
                        e.sheet_name = str(names[s])
                        e.mv_tile_id = (s - 5) * 256 + i
                        # B-E sheets: i<128 at (i%8, i/8); i>=128 at (8+i%8, (i-128)/8)
                        e.src_rect = Rect2i((i % 8 + (8 if i >= 128 else 0)) * TS,
                                ((i % 128) / 8) * TS, TS, TS)
                        e.atlas = Vector2i(row % PACK_COLS, row / PACK_COLS)
                        entries.append(e)
                        row += 1

        return {"entries": entries, "rows": (row + PACK_COLS - 1) / PACK_COLS}


func _table_id_for_kind(kind: int) -> int:
        # 0 = FLOOR, 1 = WALL, 2 = WATERFALL
        if kind < 16:
                return 2 if (kind >= 5 and kind % 2 == 1) else 0
        if kind < 48:
                return 0
        if kind < 80:
                return 1
        # A4: odd block-rows are wall sides (WALL table)
        return 1 if (kind / 8) % 2 == 1 else 0


func _table_for_id(table_id: int) -> Array:
        match table_id:
                0: return RPGMVTables.FLOOR
                1: return RPGMVTables.WALL
                2: return RPGMVTables.WATERFALL
        return RPGMVTables.FLOOR


func _frames_for_kind(kind: int) -> Array:
        if kind < 16:
                if kind < 4:
                        return [0, 1, 2] if kind < 2 else [0]
                return [0, 1, 2]
        return [0]


## Quarter rects of one composed autotile tile. A2 counter tiles ("tables")
## replicate the engine's _drawAutotile table branch: when the quadrant sits
## on a surface row (qsy 1 or 5), first blit the full table-surface quadrant
## (row 3 of the block, mirrored on qsy 1), then overdraw its lower half
## with the normal quadrant so the table edge stays on top.
func _quarters_for(kind: int, shape: int, frame: int, table: Array,
                flags: Array = []) -> Array:
        var block := RPGMVTables.autotile_block(kind, shape, frame)
        if block.x < 0 or shape >= table.size():
                return []
        var bx: int = block.x
        var by: int = block.y
        var is_table := false
        if kind >= 16 and kind < 48:  # A2 only
                var mv_id := RPGMVTileCodec.TILE_ID_A1 + kind * 48 + shape
                is_table = mv_id < flags.size() and bool(int(flags[mv_id]) & 0x0080)
        var qs: Array = []
        for i in 4:
                var qu: Array = table[shape][i]
                var qsx: int = qu[0]
                var qsy: int = qu[1]
                if is_table and (qsy == 1 or qsy == 5):
                        var qsx2: int = qsx if qsy == 5 else [0, 3, 2, 1][qsx]
                        qs.append({
                                "sx": (bx * 2 + qsx2) * 24,
                                "sy": (by * 2 + 3) * 24,
                                "dx": (i % 2) * 24,
                                "dy": (i / 2) * 24,
                                "w": 24,
                                "h": 24,
                        })
                        qs.append({
                                "sx": (bx * 2 + qsx) * 24,
                                "sy": (by * 2 + qsy) * 24,
                                "dx": (i % 2) * 24,
                                "dy": (i / 2) * 24 + 12,
                                "w": 24,
                                "h": 12,
                        })
                else:
                        qs.append({
                                "sx": (bx * 2 + qsx) * 24,
                                "sy": (by * 2 + qsy) * 24,
                                "dx": (i % 2) * 24,
                                "dy": (i / 2) * 24,
                                "w": 24,
                                "h": 24,
                        })
        return qs


# ---------------------------------------------------------------- atlas render

func _render_atlas(plan: Dictionary) -> Image:
        var rows: int = plan["rows"]
        var entries: Array = plan["entries"]
        var img := Image.create(PACK_COLS * TS, maxi(1, rows) * TS, false, Image.FORMAT_RGBA8)
        for e in entries:
                if e.is_autotile:
                        for qd in e.quarters:
                                img.blend_rect(e.sheet,
                                        Rect2i(qd["sx"], qd["sy"], qd["w"], qd["h"]),
                                        Vector2i(e.atlas.x * TS + qd["dx"], e.atlas.y * TS + qd["dy"]))
                else:
                        img.blend_rect(e.sheet, e.src_rect, Vector2i(e.atlas.x * TS, e.atlas.y * TS))
        return img


# ---------------------------------------------------------------- tileset def

func _define_custom_data(ts: TileSet) -> void:
        var defs := [
                {"name": "passage", "type": TYPE_INT},
                {"name": "mv_flags", "type": TYPE_INT},
                {"name": "terrain_tag", "type": TYPE_INT},
                {"name": "mv_tile_id", "type": TYPE_INT},
                {"name": "sheet", "type": TYPE_STRING},
                {"name": "kind", "type": TYPE_INT},
                {"name": "shape", "type": TYPE_INT},
        ]
        for layer in defs:
                var idx := ts.get_custom_data_layers_count()
                ts.add_custom_data_layer()
                ts.set_custom_data_layer_name(idx, layer["name"])
                ts.set_custom_data_layer_type(idx, layer["type"])


## One Godot terrain set per present autotile kind; returns
## {kind -> terrain set index}.
func _define_terrains(ts: TileSet, plan: Dictionary) -> Dictionary:
        var terrain_of_group := {}
        var entries: Array = plan["entries"]
        var kinds := {}
        for e in entries:
                if e.is_autotile:
                        kinds[e.kind] = true
        var kind_list: Array = kinds.keys()
        kind_list.sort()
        for kind in kind_list:
                var table_id := _table_id_for_kind(kind)
                var mode := TileSet.TERRAIN_MODE_MATCH_CORNERS_AND_SIDES
                if table_id != 0:
                        mode = TileSet.TERRAIN_MODE_MATCH_SIDES
                var set_idx: int = ts.get_terrain_sets_count()
                ts.add_terrain_set()
                ts.set_terrain_set_mode(set_idx, mode)
                ts.add_terrain(set_idx)
                ts.set_terrain_name(set_idx, 0, _terrain_name(kind))
                terrain_of_group[kind] = set_idx
        return terrain_of_group


func _terrain_name(kind: int) -> String:
        ## Per-sheet kind numbering: A2_07 is the 8th A2 autotile block.
        if kind < 16:
                return "A1_%02d" % kind
        if kind < 48:
                return "A2_%02d" % (kind - 16)
        if kind < 80:
                return "A3_%02d" % (kind - 48)
        return "A4_%02d" % (kind - 80)


func _add_atlas_tile(src: TileSetAtlasSource, entry, flags: Array,
                terrain_of_group: Dictionary, use_bt: bool, use_collisions: bool,
                use_navigation: bool) -> void:
        if not entry.is_real_tile:
                return  # animation frame cells: pixels only, no TileData
        src.create_tile(entry.atlas)
        var td := src.get_tile_data(entry.atlas, 0)
        var mv_id: int = entry.mv_tile_id
        var f := 0
        if mv_id > 0 and mv_id < flags.size():
                f = int(flags[mv_id])

        # custom data
        td.set_custom_data("passage", f & 0x0F)
        td.set_custom_data("mv_flags", f)
        td.set_custom_data("terrain_tag", (f & RPGMVTileCodec.FLAG_TERRAIN_TAG) >> 12)
        td.set_custom_data("mv_tile_id", mv_id)
        td.set_custom_data("sheet", entry.sheet_name)
        td.set_custom_data("kind", entry.kind)
        td.set_custom_data("shape", entry.shape)

        # star/higher tiles render above characters
        if f & RPGMVTileCodec.FLAG_STAR:
                td.z_index = 3

        # ---- Godot-native terrain: the tile belongs to terrain 0 of its kind's
        # set; every connected side/corner expects terrain 0 on that neighbour.
        if entry.is_autotile and terrain_of_group.has(entry.kind):
                var set_idx: int = terrain_of_group[entry.kind]
                var conns: Array = RPGMVTerrainPeering.shape_connections(entry.table_id, entry.shape)
                if conns != null:
                        td.set_terrain_set(set_idx)
                        td.set_terrain(0)
                        for bit in RPGMVTerrainPeering.peering_bits(conns):
                                td.set_terrain_peering_bit(int(bit), 0)

        # ---- better-terrain meta {type: kind index, peering: {bit: [type]}}
        if use_bt and entry.is_autotile:
                var bt_type: int = entry.kind
                var meta := {"type": bt_type}
                var conns: Array = RPGMVTerrainPeering.shape_connections(entry.table_id, entry.shape)
                if conns != null:
                        for bit in RPGMVTerrainPeering.peering_bits(conns):
                                meta[int(bit)] = [bt_type]
                td.set_meta("_better_terrain", meta)

        # ---- collision from MV passage bits (bit set = blocked)
        if use_collisions:
                _add_collision(td, f)

        # ---- navigation on fully walkable tiles
        if use_navigation and (f & 0x0F) == 0:
                _add_navigation(td)


## MV: bit SET = blocked. Full block (0x0F) = one square polygon;
## partial blocks = 12px strip per blocked direction.
func _add_collision(td: TileData, f: int) -> void:
        var blocked := f & 0x0F
        if blocked == 0:
                return
        if blocked == 0x0F:
                td.add_collision_polygon(0)
                td.set_collision_polygon_points(0, td.get_collision_polygons_count(0) - 1,
                        PackedVector2Array([Vector2(0, 0), Vector2(48, 0), Vector2(48, 48), Vector2(0, 48)]))
                return
        if f & RPGMVTileCodec.FLAG_BLOCK_DOWN:
                td.add_collision_polygon(0)
                td.set_collision_polygon_points(0, td.get_collision_polygons_count(0) - 1,
                        PackedVector2Array([Vector2(0, 36), Vector2(48, 36), Vector2(48, 48), Vector2(0, 48)]))
        if f & RPGMVTileCodec.FLAG_BLOCK_UP:
                td.add_collision_polygon(0)
                td.set_collision_polygon_points(0, td.get_collision_polygons_count(0) - 1,
                        PackedVector2Array([Vector2(0, 0), Vector2(48, 0), Vector2(48, 12), Vector2(0, 12)]))
        if f & RPGMVTileCodec.FLAG_BLOCK_LEFT:
                td.add_collision_polygon(0)
                td.set_collision_polygon_points(0, td.get_collision_polygons_count(0) - 1,
                        PackedVector2Array([Vector2(0, 0), Vector2(12, 0), Vector2(12, 48), Vector2(0, 48)]))
        if f & RPGMVTileCodec.FLAG_BLOCK_RIGHT:
                td.add_collision_polygon(0)
                td.set_collision_polygon_points(0, td.get_collision_polygons_count(0) - 1,
                        PackedVector2Array([Vector2(36, 0), Vector2(48, 0), Vector2(48, 48), Vector2(36, 48)]))


## Navigation: one shared NavigationPolygon resource per distinct tile
## (a single centre square region; Godot resources are reference-counted
## so sharing them across TileData is cheap and keeps .tres small).
var _nav_poly_cache: Dictionary = {}

func _shared_nav_poly() -> NavigationPolygon:
        if _nav_poly_cache.has("nav"):
                return _nav_poly_cache["nav"]
        var poly := NavigationPolygon.new()
        poly.add_outline(PackedVector2Array([
                Vector2(12, 12), Vector2(36, 12), Vector2(36, 36), Vector2(12, 36)]))
        poly.make_polygons_from_outlines()
        _nav_poly_cache["nav"] = poly
        return poly


func _add_navigation(td: TileData) -> void:
        td.set_navigation_polygon(0, _shared_nav_poly())


## A1 animations: animated kinds got 3 horizontal cells in the atlas
## (frames 0,1,2); the base tile declares the animation on the source.
## Water surfaces replicate the engine cycle [0,1,2,1] with per-frame
## durations (0.5, 1.0, 0.5 s); waterfalls cycle 0,1,2 at 0.5 s each.
func _add_animations(src: TileSetAtlasSource, plan: Dictionary) -> void:
        var entries: Array = plan["entries"]
        for e in entries:
                if e.is_autotile and e.is_real_tile and e.frame == 0:
                        var frames := _frames_for_kind(e.kind)
                        if frames.size() < 2:
                                continue
                        var base: Vector2i = e.atlas
                        src.set_tile_animation_columns(base, 3)
                        src.set_tile_animation_separation(base, Vector2i.ZERO)
                        src.set_tile_animation_frames_count(base, 3)
                        src.set_tile_animation_speed(base, 1.0)
                        var is_waterfall: bool = e.table_id == 2
                        if is_waterfall:
                                # waterfalls: 3 frames, 0.5 s each (engine: frame % 3 every
                                # 30 game frames = 0.5 s at 60 fps)
                                for i in 3:
                                        src.set_tile_animation_frame_duration(base, i, 0.5)
                        else:
                                # water: engine plays surface index [0,1,2,1]; frame 1 is
                                # shown twice as long
                                src.set_tile_animation_frame_duration(base, 0, 0.5)
                                src.set_tile_animation_frame_duration(base, 1, 1.0)
                                src.set_tile_animation_frame_duration(base, 2, 0.5)


# ---------------------------------------------------------------- better-terrain

## better-terrain TileSet meta: terrains list [name, color, type,
## categories, icon] + decoration entry + version.
## Every terrain is TerrainType.MATCH_TILES (0): on square tilesets the
## plugin accepts all 8 peering cells (4 sides + 4 corners), which is
## exactly the connection model our Godot-native terrains encode
## (MATCH_CORNERS_AND_SIDES floors / MATCH_SIDES walls) — both systems
## pick the same tile for the same neighborhood.
## Colors: deterministic golden-angle hue wheel (stable across builds).
func _bt_terrain_list(plan: Dictionary) -> Array:
        var terrains: Array = []
        var entries: Array = plan["entries"]
        var kinds := {}
        for e in entries:
                if e.is_autotile:
                        kinds[e.kind] = true
        var kind_list: Array = kinds.keys()
        kind_list.sort()
        for kind in kind_list:
                var hue := fposmod(float(kind) * 0.618033988749895, 1.0)
                var color := Color.from_hsv(hue, 0.55, 0.9)
                terrains.append([_terrain_name(kind), color, 0, [], {}])
        return terrains


func _apply_bt_meta(ts: TileSet, terrains: Array) -> void:
        var meta := {
                "terrains": terrains,
                "decoration": ["Decoration", Color.DIM_GRAY, 3, [],
                        {"path": "res://addons/better-terrain/icons/Decoration.svg"}],
                "version": "0.2",
        }
        ts.set_meta("_better_terrain", meta)


# ---------------------------------------------------------------- helpers

func _load_sheets(names: Array) -> Array:
        var sheets: Array = []
        for n in names:
                sheets.append(project.get_sheet(str(n)))
        return sheets


func _sanitize(name: String) -> String:
        var s := name.strip_edges()
        var out := ""
        for c in s:
                if c.is_valid_identifier() or c == "_" or c == "-" or c.is_valid_int():
                        out += c
                elif c == " ":
                        out += "_"
        return out if out != "" else "Tileset"
