@tool
class_name RPGMVMapSceneBuilder
extends RefCounted
## Builds a full Godot scene for one RPG Maker MV/MZ map, using
## TileMapLayer nodes with z-index configured for the MV render order,
## shadow quadrants, table edges and event sprites.
##
## MV paint order (Tilemap.Renderer._paintTiles, per cell):
##   t0, t1 (below characters), shadow bits, table edge, t2, t3,
##   then characters/events, then star tiles (0x10) on top.
## Translated to Godot layers (TileMapLayer.z_index, one per MV source
## layer so stacked tiles never overwrite each other):
##   z=0   Ground     MV layer 0, non-star
##   z=1   Layer1     MV layer 1, non-star
##   z=2   Shadows    MV shadow quadrant bits (50% black, inline TileSet)
##   z=2   TableEdges A2 counter edge strips (inline TileSet, after Shadows)
##   z=3   Layer2     MV layer 2, non-star
##   z=4   Layer3     MV layer 3, non-star
##   z=5   Events     Node2D (y-sorted) with event Sprite2D placeholders
##   z=6-9 Overhead0-3  star tiles of MV layers 0-3 (above characters)
##
## The root Node2D carries the rpgmv_* metadata used by the map tree
## builder; transfer events (command 201) are recorded for wiring.
##
## Options:
##   tileset_res: path to the .res built by RPGMVTilesetBuilder
##                (auto: builds it into out_dir when missing)
##   png: also save a PNG render of the map (default true)
##   include_events: add event placeholder nodes with sprites (default true)

const TS := 48
const Q := 24
const FLAG_COUNTER := 0x0080

var project: RPGMVProject
var log_lines: PackedStringArray = []

# ---- per-build state -------------------------------------------------------
var _flags: Array = []
var _lookup: Dictionary = {}          # mv_tile_id -> atlas coord (source 0)
var _shadow_ts: TileSet
var _edge_ts: TileSet
var _edge_coords: Dictionary = {}     # mv_tile_id -> Vector2i in edge atlas
var _edge_img: Image
var _edge_sheet: Image
var _char_tex_cache: Dictionary = {}  # characterName -> ImageTexture
var _tile_tex_cache: Dictionary = {}  # mv_tile_id -> AtlasTexture


## Build the scene for [code]map_id[/code]; writes
## <out>/Map<id> - <name>.tscn (+ .png when options.png).
## Returns the .tscn path or "".
func build(map_id: int, out_dir: String, options: Dictionary = {}) -> String:
        var m: Dictionary = project.get_map(map_id)
        if m.is_empty():
                push_warning("rpgmv2godot: map %d not found" % map_id)
                return ""
        var w := int(m.get("width", 0))
        var h := int(m.get("height", 0))
        var tileset_id := int(m.get("tilesetId", 0))
        var tileset := project.get_tileset(tileset_id)
        if tileset.is_empty():
                push_warning("rpgmv2godot: tileset %d not found for map %d" % [tileset_id, map_id])
                return ""

        DirAccess.make_dir_recursive_absolute(out_dir)
        var include_events: bool = options.get("include_events", true)
        var with_png: bool = options.get("png", true)

        # ---- resolve the TileSet resource ------------------------------------
        var ts_res: TileSet
        var ts_path: String = options.get("tileset_res", "")
        if ts_path == "" or not ResourceLoader.exists(ts_path):
                var base := RPGMVTilesetBuilder.new()
                base.project = project
                ts_path = base.build(tileset_id, out_dir, options)
                if ts_path == "" and options.has("tileset_res"):
                        push_warning("rpgmv2godot: TileSet resource missing (%s)" % ts_path)
                        return ""
        ts_res = load(ts_path)

        # ---- per-build state ---------------------------------------------------
        _flags = tileset.get("flags", [])
        _lookup = _build_lookup(ts_res)
        _shadow_ts = _make_shadow_tileset()
        _edge_ts = null
        _edge_coords = {}
        _edge_img = null
        _edge_sheet = _a2_sheet(tileset)
        _char_tex_cache = {}
        _tile_tex_cache = {}

        # ---- create the scene --------------------------------------------------
        var root := Node2D.new()
        root.name = _sanitize("Map%03d_%s" % [map_id, project.map_name(map_id)])
        root.set_meta("rpgmv_map_id", map_id)
        root.set_meta("rpgmv_width", w)
        root.set_meta("rpgmv_height", h)
        root.set_meta("rpgmv_tileset_id", tileset_id)
        root.y_sort_enabled = true

        var layers := _make_layer_nodes()
        layers.ground.tile_set = ts_res
        layers.layer1.tile_set = ts_res
        layers.shadows.tile_set = _shadow_ts
        layers.layer2.tile_set = ts_res
        layers.layer3.tile_set = ts_res
        layers.s0.tile_set = ts_res
        layers.s1.tile_set = ts_res
        layers.s2.tile_set = ts_res
        layers.s3.tile_set = ts_res
        for key in ["ground", "layer1", "shadows", "layer2", "layer3", "s0", "s1", "s2", "s3"]:
                root.add_child(layers[key])
                layers[key].owner = root
        # TableEdges tileset is built after a pre-scan of the needed edge tiles
        # (pass 1 below); the node is inserted after Shadows so both share z=2
        # and the tree order reproduces the engine's shadow->edge sequence.

        # ---- pass 1: collect the table-edge tiles this map needs ---------------
        var data: Array = m.get("data", [])
        var size := w * h
        var edge_ids := {}
        if _edge_sheet != null and data.size() >= size * 6:
                for y in h:
                        for x in w:
                                var base := y * w + x
                                var t0 := int(data[base])
                                var t1 := int(data[size + base])
                                var upper1 := 0 if y == 0 else int(data[size + (y - 1) * w + x])
                                if y > 0 and _is_table(upper1) and not _is_table(t1) \
                                                and not RPGMVTileCodec.is_shadowing(t0):
                                        edge_ids[upper1] = true
        if not edge_ids.is_empty():
                _build_edge_tileset(edge_ids.keys())
                layers.edges.tile_set = _edge_ts
                root.add_child(layers.edges)
                layers.edges.owner = root

        # ---- pass 2: paint tiles ------------------------------------------------
        var painted := 0
        var skipped := 0
        if data.size() >= size * 6:
                for y in h:
                        for x in w:
                                var base := y * w + x
                                var t0 := int(data[base])
                                var t1 := int(data[size + base])
                                var upper1 := 0 if y == 0 else int(data[size + (y - 1) * w + x])
                                var bits := int(data[4 * size + base])
                                var li := 0
                                for t in [t0, t1, int(data[2 * size + base]), int(data[3 * size + base])]:
                                        if t > 0:
                                                var coord: Vector2i = _lookup.get(t, Vector2i(-1, -1))
                                                if coord.x < 0:
                                                        skipped += 1
                                                elif bool(int(_flag_of(t)) & RPGMVTileCodec.FLAG_STAR):
                                                        layers["s%d" % li].set_cell(Vector2i(x, y), 0, coord)
                                                else:
                                                        layers[["ground", "layer1", "layer2", "layer3"][li]].set_cell(
                                                                        Vector2i(x, y), 0, coord)
                                                painted += 1
                                        li += 1
                                # shadow quadrants (drawn between MV layers 1 and 2); MV stores
                                # the quadrant bits in the low nibble (values may have the 0x80000000
                                # sign bit set, so mask before using them as an atlas coordinate)
                                if bits & 0x0F:
                                        layers.shadows.set_cell(Vector2i(x, y), 0, Vector2i(bits & 0x0F, 0))
                                # table edge: bottom strip of the table tile above this cell
                                if _edge_ts != null and y > 0 and _is_table(upper1) \
                                                and not _is_table(t1) and not RPGMVTileCodec.is_shadowing(t0):
                                        var ecoord: Vector2i = _edge_coords.get(upper1, Vector2i(-1, -1))
                                        if ecoord.x >= 0:
                                                layers.edges.set_cell(Vector2i(x, y), 0, ecoord)
        log_lines.append("painted %d cells, %d skipped (no atlas tile)" % [painted, skipped])

        # ---- events as sprite placeholders ---------------------------------------
        if include_events:
                var ev_root := Node2D.new()
                ev_root.name = "Events"
                ev_root.z_index = 3
                ev_root.y_sort_enabled = true
                root.add_child(ev_root)
                ev_root.owner = root
                var sprites := 0
                for e in m.get("events", []):
                        if e is Dictionary and not e.is_empty():
                                var ev_node := _make_event_node(e, ts_res)
                                ev_root.add_child(ev_node)
                                ev_node.owner = root
                                # PackedScene.pack only serializes nodes whose owner is set:
                                # the event's Sprite2D must point at the scene root too.
                                for c in ev_node.get_children():
                                        c.owner = root
                                if ev_node.get_child_count() > 0:
                                        sprites += 1
                log_lines.append("events: %d nodes, %d with sprite" % [ev_root.get_child_count(), sprites])

        # ---- save ------------------------------------------------------------------
        var scene_name := "Map%03d - %s" % [map_id, _sanitize(project.map_name(map_id))]
        var tscn_path := out_dir.path_join(scene_name + ".tscn")
        var packed := PackedScene.new()
        packed.pack(root)
        var err := ResourceSaver.save(packed, tscn_path)
        if err != OK:
                push_warning("rpgmv2godot: scene save failed (%d)" % err)
                return ""

        # ---- optional PNG ------------------------------------------------------------
        if with_png:
                var r := RPGMVMapRenderer.new()
                r.project = project
                var img := r.render_map(map_id)
                img.save_png(out_dir.path_join(scene_name + ".png"))
                log_lines.append("rendered " + scene_name + ".png")

        return tscn_path


# ---------------------------------------------------------------- internals

func _make_layer_nodes() -> Dictionary:
        var ground := TileMapLayer.new()
        ground.name = "Ground"
        ground.z_index = 0
        var layer1 := TileMapLayer.new()
        layer1.name = "Layer1"
        layer1.z_index = 1
        var shadows := TileMapLayer.new()
        shadows.name = "Shadows"
        shadows.z_index = 2
        var edges := TileMapLayer.new()
        edges.name = "TableEdges"
        edges.z_index = 2
        var layer2 := TileMapLayer.new()
        layer2.name = "Layer2"
        layer2.z_index = 3
        var layer3 := TileMapLayer.new()
        layer3.name = "Layer3"
        layer3.z_index = 4
        var s0 := TileMapLayer.new()
        s0.name = "Overhead0"
        s0.z_index = 9
        var s1 := TileMapLayer.new()
        s1.name = "Overhead1"
        s1.z_index = 10
        var s2 := TileMapLayer.new()
        s2.name = "Overhead2"
        s2.z_index = 11
        var s3 := TileMapLayer.new()
        s3.name = "Overhead3"
        s3.z_index = 12
        return {"ground": ground, "layer1": layer1, "shadows": shadows, "edges": edges,
                        "layer2": layer2, "layer3": layer3,
                        "s0": s0, "s1": s1, "s2": s2, "s3": s3}


## mv_tile_id -> atlas coords, built from the TileSet's custom data
## (mv_tile_id layer) by scanning the atlas source.
func _build_lookup(ts: TileSet) -> Dictionary:
        var lookup := {}
        if ts.get_source_count() == 0:
                return lookup
        var src := ts.get_source(0) as TileSetAtlasSource
        if src == null:
                return lookup
        var layer_idx := _custom_data_index(ts, "mv_tile_id")
        if layer_idx < 0:
                push_warning("rpgmv2godot: TileSet has no mv_tile_id custom data layer")
                return lookup
        for t in src.get_tiles_count():
                var coord: Vector2i = src.get_tile_id(t)
                var td := src.get_tile_data(coord, 0)
                if td == null:
                        continue
                var mv_id: int = int(td.get_custom_data("mv_tile_id"))
                if mv_id > 0:
                        lookup[mv_id] = coord
        return lookup


func _custom_data_index(ts: TileSet, data_name: String) -> int:
        for i in ts.get_custom_data_layers_count():
                if ts.get_custom_data_layer_name(i) == data_name:
                        return i
        return -1


# ---- flags helpers ----------------------------------------------------------

func _flag_of(tile_id: int) -> int:
        return int(_flags[tile_id]) if tile_id > 0 and tile_id < _flags.size() else 0


func _is_table(tile_id: int) -> bool:
        # A2 (2816..4351) with the counter flag 0x80
        return tile_id >= RPGMVTileCodec.TILE_ID_A2 and tile_id < RPGMVTileCodec.TILE_ID_A3 \
                        and bool(_flag_of(tile_id) & FLAG_COUNTER)


# ---- shadow tileset (16 quadrant combinations, 50% black) --------------------

func _make_shadow_tileset() -> TileSet:
        var img := Image.create(16 * TS, TS, false, Image.FORMAT_RGBA8)
        for bits in 16:
                for i in 4:
                        if bits & (1 << i):
                                img.fill_rect(Rect2i(bits * TS + (i % 2) * Q, (i / 2) * Q, Q, Q),
                                                Color(0, 0, 0, 0.5))
        var src := TileSetAtlasSource.new()
        src.texture = ImageTexture.create_from_image(img)
        src.texture_region_size = Vector2i(TS, TS)
        for b in 16:
                src.create_tile(Vector2i(b, 0))
        var ts := TileSet.new()
        ts.tile_size = Vector2i(TS, TS)
        ts.add_source(src, 0)
        return ts


# ---- table edge tileset (one tile per counter tile id, composed on demand) ---

func _a2_sheet(tileset: Dictionary) -> Image:
        var names: Array = tileset.get("tilesetNames", [])
        if names.size() <= RPGMVTileCodec.SHEET_INDEX_A2:
                return null
        var img: Image = project.get_sheet(str(names[RPGMVTileCodec.SHEET_INDEX_A2]))
        return img


## Compose the edge strip atlas (one 48x48 cell per needed counter tile:
## the two bottom-half quadrants of the shape, engine _drawTableEdge).
func _build_edge_tileset(ids: Array) -> void:
        ids.sort()
        _edge_img = Image.create(TS, ids.size() * TS, false, Image.FORMAT_RGBA8)
        var slot := 0
        for mv_id in ids:
                var ks := RPGMVTileCodec.kind_and_shape(int(mv_id))
                var kind: int = ks.x
                var shape: int = ks.y
                var bx := (kind % 8) * 2
                var by := (kind / 8 - 2) * 3
                for i in 2:
                        if shape >= RPGMVTables.FLOOR.size():
                                continue
                        var qu: Array = RPGMVTables.FLOOR[shape][2 + i]
                        _edge_img.blend_rect(_edge_sheet,
                                        Rect2i((bx * 2 + qu[0]) * Q, (by * 2 + qu[1]) * Q + Q / 2, Q, Q / 2),
                                        Vector2i((i % 2) * Q, slot * TS))
                _edge_coords[int(mv_id)] = Vector2i(0, slot)
                slot += 1
        var src := TileSetAtlasSource.new()
        src.texture = ImageTexture.create_from_image(_edge_img)
        src.texture_region_size = Vector2i(TS, TS)
        for s in slot:
                src.create_tile(Vector2i(0, s))
        _edge_ts = TileSet.new()
        _edge_ts.tile_size = Vector2i(TS, TS)
        _edge_ts.add_source(src, 0)


# ---- events -------------------------------------------------------------------

## Event placeholder node: a Node2D at the tile (feet centre), named after
## the event, with the event data as metadata; transfer events (command 201)
## get their targets recorded for the map-tree transition wiring.
## The first page's image becomes a Sprite2D (character frame or tile) so
## the scene shows the same visuals the engine would draw.
func _make_event_node(e: Dictionary, ts_res: TileSet) -> Node2D:
        var node := Node2D.new()
        node.name = _sanitize("EV%03d_%s" % [int(e.get("id", 0)), str(e.get("name", ""))])
        node.set_meta("rpgmv_event_id", int(e.get("id", 0)))
        node.set_meta("rpgmv_event_name", str(e.get("name", "")))
        node.set_meta("rpgmv_event_x", int(e.get("x", 0)))
        node.set_meta("rpgmv_event_y", int(e.get("y", 0)))
        var pages: Array = []
        for p in e.get("pages", []):
                if p is Dictionary and not p.is_empty():
                        pages.append(p)
        # engine anchor: screenY = y*48 + 48 - shiftY (Sprite_Character.position);
        # z = priorityType*2+1 (screenZ) so priority sorts before y in Godot too.
        var shift := 0
        if not pages.is_empty():
                var img0: Dictionary = pages[0].get("image", {})
                var cname := str(img0.get("characterName", ""))
                if cname != "":
                        shift = _character_shift_y(cname)
        node.position = Vector2(int(e.get("x", 0)) * TS + TS / 2.0,
                        (int(e.get("y", 0)) + 1) * TS - shift)
        node.z_index = _event_z(pages)
        if not pages.is_empty():
                var img0: Dictionary = pages[0].get("image", {})
                node.set_meta("rpgmv_character_name", str(img0.get("characterName", "")))
                node.set_meta("rpgmv_character_index", int(img0.get("characterIndex", 0)))
                node.set_meta("rpgmv_direction", int(img0.get("direction", 2)))
                node.set_meta("rpgmv_pattern", int(img0.get("pattern", 1)))
                node.set_meta("rpgmv_tile_id", int(img0.get("tileId", 0)))
                _sprite_for_image(node, img0, ts_res)
        # collect transfer targets (command 201) across pages
        var targets: Array = []
        for p in pages:
                for cmd in p.get("list", []):
                        if cmd is Dictionary and int(cmd.get("code", 0)) == 201:
                                var prm: Array = cmd.get("parameters", [])
                                if prm.size() >= 3:
                                        targets.append({
                                                        "map": int(prm[1]),
                                                        "x": int(prm[2]),
                                                        "y": int(prm[3]),
                                                        "direction": int(prm[4]) if prm.size() > 4 else 0,
                                                        "fade": int(prm[5]) if prm.size() > 5 else 0,
                                        })
        if not targets.is_empty():
                node.set_meta("rpgmv_transfers", targets)
                node.set_meta("is_transition", true)
        return node


## Attach the page-0 Sprite2D to an event node, replicating the engine's
## character placement (Sprite_Character: anchor 0.5/1, position = screenX/
## screenY; screenY = y*48 + 48 - shiftY with shiftY 6 for normal characters,
## 0 for "!" object sheets — rpgtkoolmv/corescript rpg_objects.js).
func _sprite_for_image(node: Node2D, img: Dictionary, ts_res: TileSet) -> void:
        var cname := str(img.get("characterName", ""))
        var sprite := Sprite2D.new()
        sprite.centered = false
        if cname != "":
                var sheet: Image = project.get_character(cname)
                if sheet == null:
                        return
                var tex: ImageTexture = _char_tex_cache.get(cname)
                if tex == null:
                        tex = ImageTexture.create_from_image(sheet)
                        _char_tex_cache[cname] = tex
                # "$" anywhere in the name = big single-character sheet
                # (ImageManager.isBigCharacter; covers "!$Light1" style names).
                var big := cname.contains("$")
                var pw := sheet.get_width() / 3 if big else sheet.get_width() / 12
                var ph := sheet.get_height() / 4 if big else sheet.get_height() / 8
                var char_index := int(img.get("characterIndex", 0))
                var blk_x := 0 if big else (char_index % 4) * 3
                var blk_y := 0 if big else (char_index / 4) * 4
                var row_y := (int(img.get("direction", 2)) - 2) / 2
                var sx := (blk_x + int(img.get("pattern", 1))) * pw
                var sy := (blk_y + row_y) * ph
                sprite.texture = tex
                sprite.region_enabled = true
                sprite.region_rect = Rect2(sx, sy, pw, ph)
                # node sits at the engine anchor screenY (feet minus shiftY):
                # the sprite frame bottom aligns exactly with the node origin.
                # The x offset uses the same integer floor as the PNG renderer
                # so odd-width frames land on the same pixel column.
                sprite.position = Vector2(((TS - pw) >> 1) - TS / 2.0, -ph)
                node.add_child(sprite)
        elif int(img.get("tileId", 0)) > 0:
                var tile_id := int(img.get("tileId", 0))
                var coord: Vector2i = _lookup.get(tile_id, Vector2i(-1, -1))
                if coord.x < 0 or ts_res.get_source_count() == 0:
                        return
                var tex: AtlasTexture = _tile_tex_cache.get(tile_id)
                if tex == null:
                        var src := ts_res.get_source(0) as TileSetAtlasSource
                        tex = AtlasTexture.new()
                        tex.atlas = src.texture
                        tex.region = Rect2(coord.x * TS, coord.y * TS, TS, TS)
                        _tile_tex_cache[tile_id] = tex
                sprite.texture = tex
                sprite.position = Vector2(-TS / 2.0, -TS)
                node.add_child(sprite)


## ImageManager.isObjectCharacter: a leading run of '!'/'$' containing '!'.
## Object characters anchor at the tile bottom; normal characters stand
## 6 px above it (Game_CharacterBase.shiftY).
func _character_shift_y(cname: String) -> int:
        var i := 0
        while i < cname.length() and (cname[i] == "!" or cname[i] == "$"):
                i += 1
        return 0 if cname.substr(0, i).contains("!") else 6


## Game_CharacterBase.screenZ = priorityType * 2 + 1.
func _event_z(pages: Array) -> int:
        for p in pages:
                if p is Dictionary and not p.is_empty():
                        return int(p.get("priorityType", 1)) * 2 + 1
        return 3


func _sanitize(name: String) -> String:
        var out := ""
        for c in name.strip_edges():
                if c.is_valid_identifier() or c == "_" or c == "-" or (c >= "0" and c <= "9"):
                        out += c
                elif c == " ":
                        out += "_"
        return out if out != "" else "Node"
