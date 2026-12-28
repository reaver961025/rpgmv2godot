@tool
class_name RPGMVTileSemantics
extends RefCounted
## Text semantics for every tile of an RPG Maker MV/MZ tileset, so AI agents
## WITHOUT image understanding can draw and read maps from words alone.
##
## The catalog describes, for every generated atlas tile:
##   - identity: mv_tile_id, sheet, kind, shape, atlas coords, terrain name
##   - structure: autotile table (FLOOR/WALL/WATERFALL), 8-connection
##     signature (which sides/corners connect — the autotile behavior)
##   - gameplay: passage bits, star (above characters), counter, terrain tag
##   - material: deterministic pixel analysis (avg color + material family:
##     water/grass/earth/stone/wood/metal/fire/snow...)
##   - a composed human/AI-readable description
##
## DESCRIPTION SOURCES (first match wins):
##   1. overrides: <project>/semantics/<sheet>.json  — {"A2_07": "...",
##      "mv:2864": "..."} hand-written or AI-curated descriptions
##      (the "custom semantic tilesets" of this task)
##   2. structural rules: the RM sheet layout itself (A1 water/waterfall
##      blocks, A2 floors, A3 roofs/walls, A4 walls, A5 floors, B-E
##      decorations)
##   3. pixel heuristics: avg color/material of the kind's block
##
## Bidirectional use:
##   - GENERATE: RPGMVMapRecipe turns text recipes into maps using these
##     descriptions (terrain refs auto-shape like the RM editor).
##   - ANALYZE: RPGMVMapAnalyzer describes an existing map cell by cell.

var project: RPGMVProject
var catalog: Dictionary = {}   # tileset_id -> catalog Dictionary (see build_catalog)

const MATERIALS := [
        {"id": "water", "label": "water", "hue": [0.45, 0.72], "min_sat": 0.25, "max_val": 0.85},
        {"id": "grass", "label": "grass / vegetation", "hue": [0.18, 0.45], "min_sat": 0.25},
        {"id": "fire", "label": "fire / lava", "hue": [0.0, 0.11], "min_sat": 0.55},
        {"id": "magic", "label": "magic / purple", "hue": [0.72, 0.92], "min_sat": 0.35},
        {"id": "earth", "label": "dirt / sand", "hue": [0.07, 0.18], "min_sat": 0.2},
]

var _material_cache: Dictionary = {}


## Build (or return cached) the semantic catalog of a tileset.
func build_catalog(tileset_id: int) -> Dictionary:
        if catalog.has(tileset_id):
                return catalog[tileset_id]
        var tileset := project.get_tileset(tileset_id)
        if tileset.is_empty():
                return {}
        var names: Array = tileset.get("tilesetNames", [])
        var flags: Array = tileset.get("flags", [])
        var overrides := _load_overrides(names)

        var kinds: Dictionary = {}    # kind -> kind info (desc, material)
        var tiles: Array = []
        var terrain_counts := {}

        # ---- autotiles: one kind info + one tile entry per (kind, shape)
        for ki in 4:
                var sheet_name := str(names[ki]) if ki < names.size() else ""
                if sheet_name == "":
                        continue
                var sheet := project.get_sheet(sheet_name)
                if sheet == null:
                        continue
                var kind_lo: int = [0, 16, 48, 80][ki]
                var kind_hi: int = [16, 48, 80, 128][ki]
                for kind in range(kind_lo, kind_hi):
                        if not _kind_has_block(kind, sheet):
                                continue
                        var table_id := _table_id_for_kind(kind)
                        var kind_desc := _kind_description(kind, table_id)
                        var material := _material_for_block(sheet, kind)
                        var ov: String = _override_for(overrides, kind, -1)
                        if ov != "":
                                kind_desc = ov
                        kinds[kind] = {
                                "kind": kind, "sheet": sheet_name, "table": _table_name(table_id),
                                "description": kind_desc, "material": material.id,
                                "avg_color": material.color.to_html(false),
                        }
                        var shapes := 48 if table_id == 0 else (16 if table_id == 1 else 4)
                        for shape in shapes:
                                var mv_id: int = RPGMVTileCodec.TILE_ID_A1 + kind * 48 + shape
                                var f := _flags_of(flags, mv_id)
                                var conns: Array = RPGMVTerrainPeering.shape_connections(table_id, shape)
                                tiles.append({
                                        "mv_tile_id": mv_id,
                                        "ref": _terrain_name(kind),
                                        "sheet": sheet_name,
                                        "kind": kind, "shape": shape,
                                        "table": _table_name(table_id),
                                        "passage": f & 0x0F, "star": bool(f & RPGMVTileCodec.FLAG_STAR),
                                        "counter": bool(f & RPGMVTileCodec.FLAG_COUNTER),
                                        "terrain_tag": (f & 0xF000) >> 12,
                                        "connections": conns,
                                        "material": material.id,
                                        "avg_color": material.color.to_html(false),
                                        "description": _tile_description(kind_desc, table_id, shape, conns, f),
                                })
                                terrain_counts[_terrain_name(kind)] = shapes

        # ---- plain sheets: A5 + B..E
        var plain_slots := [
                {"slot": 4, "sheet_name": str(names[4]) if names.size() > 4 else "", "label": "A5 plain"},
        ]
        for s in range(5, 9):
                if names.size() > s:
                        plain_slots.append({"slot": s, "sheet_name": str(names[s]), "label": ["B", "C", "D", "E"][s - 5]})
        for slot in plain_slots:
                var sheet_name: String = slot["sheet_name"]
                if sheet_name == "":
                        continue
                var sheet := project.get_sheet(sheet_name)
                if sheet == null:
                        continue
                var count := 128 if slot["slot"] == 4 else 256
                for i in count:
                        var mv_id: int = (RPGMVTileCodec.TILE_ID_A5 if slot["slot"] == 4
                                        else (slot["slot"] - 5) * 256 + i)
                        if mv_id == 0:
                                continue  # tile id 0 = empty cell, never a real tile
                        var origin: Vector2i = RPGMVTileCodec.plain_tile_origin(mv_id)
                        var material := _material_for_rect(sheet,
                                        Rect2i(origin.x, origin.y, 48, 48))
                        var f := _flags_of(flags, mv_id)
                        var desc := "plain tile %s/%d %s — %s, %s" % [
                                        slot["label"], i, sheet_name,
                                        material.label, _passage_words(f)]
                        var ov: String = _override_for(overrides, -1, mv_id)
                        if ov != "":
                                desc = ov
                        tiles.append({
                                "mv_tile_id": mv_id,
                                "ref": "%s/%d" % [slot["label"].split(" ")[0], i],
                                "sheet": sheet_name, "kind": -1, "shape": -1,
                                "table": "PLAIN",
                                "passage": f & 0x0F, "star": bool(f & RPGMVTileCodec.FLAG_STAR),
                                "counter": bool(f & RPGMVTileCodec.FLAG_COUNTER),
                                "terrain_tag": (f & 0xF000) >> 12,
                                "connections": [],
                                "material": material.id,
                                "avg_color": material.color.to_html(false),
                                "description": desc,
                        })

        var out := {
                "tileset_id": tileset_id,
                "tileset_name": str(tileset.get("name", "")),
                "sheets": names,
                "kinds": kinds,
                "tiles": tiles,
                "terrain_counts": terrain_counts,
        }
        catalog[tileset_id] = out
        return out


## Describe one tile by its global MV tile id.
func describe_tile(tileset_id: int, mv_tile_id: int) -> String:
        var c := build_catalog(tileset_id)
        if c.is_empty():
                return ""
        for t in c["tiles"]:
                if int(t["mv_tile_id"]) == mv_tile_id:
                        return str(t["description"])
        return ""


## Describe a whole terrain (kind) in words.
func describe_terrain(tileset_id: int, terrain_name: String) -> String:
        var c := build_catalog(tileset_id)
        if c.is_empty():
                return ""
        for kind in c["kinds"]:
                var k: Dictionary = c["kinds"][kind]
                if _terrain_name(int(kind)) == terrain_name:
                        return str(k["description"])
        return ""


## Search tiles by free text: matches terrain ref, sheet, material, or any
## word of the description. Returns matching tile Dictionaries.
func search_tiles(tileset_id: int, query: String, limit: int = 40) -> Array:
        var c := build_catalog(tileset_id)
        if c.is_empty():
                return []
        var q := query.to_lower().strip_edges()
        var terms := q.split(" ", false)
        var out: Array = []
        for t in c["tiles"]:
                var hay := str(t["description"]).to_lower() + " " + str(t["ref"]).to_lower() \
                                + " " + str(t["material"]).to_lower()
                var all := true
                for term in terms:
                        if not hay.contains(term):
                                all = false
                                break
                if all:
                        out.append(t)
                        if out.size() >= limit:
                                break
        return out


## Resolve a reference used in recipes to a global mv tile id.
## Formats: "A2_07" (terrain), "mv:2864" (raw id), "B/12" (plain tile),
## or any description text (first search hit).
func resolve_ref(tileset_id: int, ref: String) -> int:
        var c := build_catalog(tileset_id)
        if c.is_empty():
                return -1
        var r := ref.strip_edges()
        if r.begins_with("mv:"):
                return int(r.substr(3))
        for t in c["tiles"]:
                if str(t["ref"]) == r:
                        return int(t["mv_tile_id"])
        # kind by terrain name: shape 0
        for kind in c["kinds"]:
                if _terrain_name(int(kind)) == r:
                        return RPGMVTileCodec.TILE_ID_A1 + int(kind) * 48
        var hits := search_tiles(tileset_id, r, 1)
        if not hits.is_empty():
                return int(hits[0]["mv_tile_id"])
        return -1


## Export the AI-facing vocabulary (markdown) for a tileset: a table of
## terrains with descriptions + connection semantics + representative tile.
func export_vocabulary(tileset_id: int, out_path: String) -> String:
        var c := build_catalog(tileset_id)
        if c.is_empty():
                return ""
        var md := "# Tile vocabulary — %s (tileset %d)\n\n" % [c["tileset_name"], tileset_id]
        md += "Terrains (autotile groups). `ref` is the stable id used in recipes.\n"
        md += "Connections: which neighbors must hold the SAME terrain for the tile to blend (l left, t top, r right, b bottom, + corner marks).\n\n"
        md += "| ref | sheet | autotile type | description | material |\n|---|---|---|---|---|\n"
        for kind in c["kinds"]:
                var k: Dictionary = c["kinds"][kind]
                md += "| %s | %s | %s | %s | %s |\n" % [
                                _terrain_name(int(kind)), k["sheet"], k["table"],
                                k["description"], k["material"]]
        md += "\nPlain tiles (fixed, no autoshaping): %d entries — search or use `mv:<id>` refs.\n" % (
                c["tiles"].size() - c["kinds"].size())
        DirAccess.make_dir_recursive_absolute(out_path.get_base_dir())
        var f := FileAccess.open(out_path, FileAccess.WRITE)
        if f:
                f.store_string(md)
                f.close()
        return out_path


## Export the full machine catalog as JSON.
func export_catalog(tileset_id: int, out_path: String) -> String:
        var c := build_catalog(tileset_id)
        if c.is_empty():
                return ""
        var slim := {
                "tileset_id": c["tileset_id"],
                "tileset_name": c["tileset_name"],
                "sheets": c["sheets"],
                "kinds": c["kinds"],
                "tiles": c["tiles"],
        }
        DirAccess.make_dir_recursive_absolute(out_path.get_base_dir())
        var f := FileAccess.open(out_path, FileAccess.WRITE)
        if f:
                f.store_string(JSON.stringify(slim, "\t"))
                f.close()
        return out_path


# ------------------------------------------------------------------ descriptions

func _tile_description(kind_desc: String, table_id: int, shape: int,
                conns: Array, f: int) -> String:
        var shape_word := _shape_word(table_id, shape, conns)
        return "%s — %s; %s, %s" % [kind_desc, shape_word,
                        _passage_words(f), _flag_words(f)]


func _shape_word(table_id: int, shape: int, conns: Array) -> String:
        var dirs := ""
        for i in 4:
                if conns[i]:
                        dirs += ["l", "t", "r", "b"][i]
        if table_id == 0:
                if shape == 0:
                        return "shape 0: interior (blends with all 8 neighbors)"
                if shape == 47:
                        return "shape 47: isolated island (no neighbor blends)"
                return "shape %d: blends %s%s" % [shape, dirs, _corner_marks(conns)]
        if table_id == 1:
                if shape == 0:
                        return "wall face (connected on 4 sides)"
                if shape == 15:
                        return "wall pillar (isolated column)"
                return "wall shape %d: blends %s" % [shape, dirs]
        return "waterfall shape %d: blends %s" % [shape, dirs]


func _corner_marks(conns: Array) -> String:
        var marks := ""
        for i in [4, 5, 6, 7]:
                if conns[i]:
                        marks += ["+tl", "+tr", "+bl", "+br"][i - 4]
        return marks


func _passage_words(f: int) -> String:
        var blocked := f & 0x0F
        if blocked == 0:
                return "fully walkable"
        if blocked == 0x0F:
                return "fully blocked"
        var words: Array = []
        if f & 1: words.append("no-exit-down")
        if f & 2: words.append("no-exit-left")
        if f & 4: words.append("no-exit-right")
        if f & 8: words.append("no-exit-up")
        return "partial passage: " + ", ".join(words)


func _flag_words(f: int) -> String:
        var words: Array = []
        if f & RPGMVTileCodec.FLAG_STAR:
                words.append("star (drawn above characters)")
        if f & RPGMVTileCodec.FLAG_LADDER:
                words.append("ladder")
        if f & RPGMVTileCodec.FLAG_BUSH:
                words.append("bush")
        if f & RPGMVTileCodec.FLAG_COUNTER:
                words.append("counter")
        if f & RPGMVTileCodec.FLAG_DAMAGE:
                words.append("damage floor")
        var tag := (f & 0xF000) >> 12
        if tag > 0:
                words.append("terrain tag %d" % tag)
        return ", ".join(words) if not words.is_empty() else "no special flags"


func _kind_description(kind: int, table_id: int) -> String:
        if kind < 16:
                if table_id == 2:
                        return "A1_%02d waterfall" % kind
                return "A1_%02d %s water" % [kind, "still" if kind in [2, 3] else "animated"]
        if kind < 48:
                return "A2_%02d floor autotile (ground covering)" % (kind - 16)
        if kind < 80:
                return "A3_%02d roof / wall autotile" % (kind - 48)
        if (kind / 8) % 2 == 1:
                return "A4_%02d wall side autotile" % (kind - 80)
        return "A4_%02d wall top autotile" % (kind - 80)


func _table_name(table_id: int) -> String:
        return ["FLOOR", "WALL", "WATERFALL"][table_id]


func _table_id_for_kind(kind: int) -> int:
        if kind < 16:
                return 2 if (kind >= 5 and kind % 2 == 1) else 0
        if kind < 48:
                return 0
        if kind < 80:
                return 1
        return 1 if (kind / 8) % 2 == 1 else 0


func _terrain_name(kind: int) -> String:
        if kind < 16:
                return "A1_%02d" % kind
        if kind < 48:
                return "A2_%02d" % (kind - 16)
        if kind < 80:
                return "A3_%02d" % (kind - 48)
        return "A4_%02d" % (kind - 80)


func _flags_of(flags: Array, mv_id: int) -> int:
        if mv_id > 0 and mv_id < flags.size():
                return int(flags[mv_id])
        return 0


## A kind is present when its source block falls inside the sheet bounds.
func _kind_has_block(kind: int, sheet: Image) -> bool:
        var block := RPGMVTables.autotile_block(kind, 0, 0)
        if block.x < 0:
                return false
        var px := block.x * 48
        var py := block.y * 48
        return px + 96 <= sheet.get_width() and py + 96 <= sheet.get_height()


# ------------------------------------------------------------------ materials

func _material_for_block(sheet: Image, kind: int) -> Dictionary:
        var block := RPGMVTables.autotile_block(kind, 0, 0)
        var rect := Rect2i(block.x * 48 + 24, block.y * 48 + 24, 48, 48)
        return _material_for_rect(sheet, rect)


func _material_for_rect(sheet: Image, rect: Rect2i) -> Dictionary:
        var key := "img%d_%d_%d_%d" % [sheet.get_instance_id(),
                        rect.position.x, rect.position.y, rect.size.x]
        if _material_cache.has(key):
                return _material_cache[key]
        var col := Color(0.5, 0.5, 0.5)
        var alpha := 0.0
        var count := 0
        var r_sum := 0.0
        var g_sum := 0.0
        var b_sum := 0.0
        var x0: int = maxi(0, rect.position.x)
        var y0: int = maxi(0, rect.position.y)
        var x1: int = mini(sheet.get_width(), rect.position.x + rect.size.x)
        var y1: int = mini(sheet.get_height(), rect.position.y + rect.size.y)
        for y in range(y0, y1, 4):
                for x in range(x0, x1, 4):
                        var c := sheet.get_pixel(x, y)
                        if c.a < 0.15:
                                continue
                        count += 1
                        alpha += c.a
                        r_sum += c.r
                        g_sum += c.g
                        b_sum += c.b
        if count > 0:
                col = Color(r_sum / count, g_sum / count, b_sum / count, alpha / count)
        var m := _classify(col)
        _material_cache[key] = m
        return m


func _classify(col: Color) -> Dictionary:
        var label := "neutral"
        var id := "neutral"
        var sat: float = col.s
        var val: float = col.v
        var hue: float = col.h
        if col.a < 0.35:
                id = "transparent"
                label = "transparent / overlay"
        elif val < 0.18:
                id = "dark"
                label = "dark / void"
        elif val > 0.88 and sat < 0.15:
                id = "light"
                label = "white / bright"
        else:
                for m in MATERIALS:
                        var hr: Array = m["hue"]
                        if hue >= hr[0] and hue <= hr[1] and sat >= float(m.get("min_sat", 0.0)) \
                                        and val <= float(m.get("max_val", 1.0)):
                                id = m["id"]
                                label = m["label"]
                                break
                if id == "neutral":
                        if sat < 0.18 and val >= 0.3:
                                id = "stone"
                                label = "stone / concrete"
                        elif sat < 0.35 and val < 0.45:
                                id = "wood"
                                label = "wood / dark earth"
        return {"id": id, "label": label, "color": Color(col.r, col.g, col.b, 1.0)}


# ------------------------------------------------------------------ overrides

func _load_overrides(names: Array) -> Dictionary:
        var out := {}
        for n in names:
                var path := project.project_dir.path_join("semantics/%s.json" % n)
                if FileAccess.file_exists(path):
                        var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
                        if parsed is Dictionary:
                                out[n] = parsed
        return out


func _override_for(overrides: Dictionary, kind: int, mv_id: int) -> String:
        # exact mv id first, then terrain/kind name
        for sheet in overrides:
                var d: Dictionary = overrides[sheet]
                if kind >= 0:
                        var tn := _terrain_name(kind)
                        if d.has(tn):
                                return str(d[tn])
                if mv_id >= 0 and d.has("mv:%d" % mv_id):
                        return str(d["mv:%d" % mv_id])
        return ""
