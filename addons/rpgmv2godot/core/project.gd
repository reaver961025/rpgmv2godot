@tool
class_name RPGMVProject
extends RefCounted
## Loads a full RPG Maker MV / MZ project from its data/ + img/ folders.
##
## MV and MZ share the data format (MZ adds a few fields; all optional
## for rendering). The loader is read-only and tolerant: missing files
## produce empty collections and a warning, never a crash.
##
## Usage:
##   var p := RPGMVProject.new()
##   p.load_project("res://../game")            # folder with data/ + img/
##   var map := p.get_map(19)                   # Dictionary (raw Map019.json)
##   var tileset := p.get_tileset(map.tilesetId)

const DATA_FILES := [
        "Actors", "Animations", "Armors", "Classes", "CommonEvents", "Enemies",
        "Items", "MapInfos", "Map", "Skills", "States", "System", "Tilesets",
        "Troops", "Weapons",
]

signal progress(current: int, total: int, what: String)

var project_dir: String = ""
var data_dir: String = ""
var img_dir: String = ""
var is_mz: bool = false
var error: String = ""

var maps: Dictionary = {}          # map_id -> raw Map json (loaded lazily)
var map_infos: Array = []          # raw MapInfos.json entries
var tilesets: Array = []           # raw Tilesets.json entries
var system: Dictionary = {}
var _tileset_cache: Dictionary = {}  # id -> tileset dict
var _map_cache: Dictionary = {}
var _sheet_cache: Dictionary = {}    # sheet name -> Image
var _map_ids: PackedInt32Array = []


## Load the project at [code]dir[/code]. Returns an error string ("" = ok).
func load_project(dir: String) -> String:
        project_dir = dir.replace("\\", "/").rstrip("/")
        data_dir = project_dir.path_join("data")
        img_dir = project_dir.path_join("img")
        if not DirAccess.dir_exists_absolute(data_dir):
                error = "missing data folder: %s" % data_dir
                return error
        if not FileAccess.file_exists(data_dir.path_join("Tilesets.json")):
                error = "missing Tilesets.json in %s" % data_dir
                return error
        tilesets = _read_json(data_dir.path_join("Tilesets.json"), [])
        map_infos = _read_json(data_dir.path_join("MapInfos.json"), [])
        system = _read_json(data_dir.path_join("System.json"), {})
        # MZ detection: System.json has a "versionId"/MZ-only fields or data has
        # "MAP %05d.json"-style names; simplest marker: js/rmmz_core.js in root.
        is_mz = FileAccess.file_exists(project_dir.path_join("js/rmmz_core.js")) \
                or (not system.is_empty() and system.has("defaultSystem"))
        _map_cache.clear()
        _tileset_cache.clear()
        _sheet_cache.clear()
        maps.clear()
        _map_ids = _scan_map_ids()
        return ""


func _scan_map_ids() -> PackedInt32Array:
        var out: PackedInt32Array = []
        for e in map_infos:
                if e is Dictionary and e.get("id", -1) >= 0:
                        out.append(int(e["id"]))
        out.sort()
        return out


func _read_json(path: String, default: Variant) -> Variant:
        if not FileAccess.file_exists(path):
                push_warning("rpgmv2godot: missing %s" % path)
                return default
        var txt := FileAccess.get_file_as_string(path)
        var parsed = JSON.parse_string(txt)
        if parsed == null:
                push_warning("rpgmv2godot: invalid JSON in %s" % path)
                return default
        return parsed


## All map ids present in MapInfos.json (sorted).
func map_ids() -> PackedInt32Array:
        return _map_ids


## Raw map json (Dictionary) or {} when missing. Cached.
func get_map(map_id: int) -> Dictionary:
        if _map_cache.has(map_id):
                return _map_cache[map_id]
        var m: Dictionary = _read_json(data_dir.path_join("Map%03d.json" % map_id), {})
        if m.is_empty() or not m.has("data"):
                push_warning("rpgmv2godot: map %d not found / invalid" % map_id)
                return {}
        _map_cache[map_id] = m
        return m


## Raw tileset record (Dictionary) or {}.
func get_tileset(tileset_id: int) -> Dictionary:
        if _tileset_cache.has(tileset_id):
                return _tileset_cache[tileset_id]
        for t in tilesets:
                if t is Dictionary and int(t.get("id", -1)) == tileset_id:
                        _tileset_cache[tileset_id] = t
                        return t
        return {}


## Tileset flags array for [code]tileset_id[/code].
func get_tileset_flags(tileset_id: int) -> Array:
        var t := get_tileset(tileset_id)
        return t.get("flags", [])


func tileset_flag(tileset_id: int, tile_id: int) -> int:
        var flags := get_tileset_flags(tileset_id)
        if tile_id > 0 and tile_id < flags.size():
                return int(flags[tile_id])
        return 0


## Normalize any loaded image to RGBA8 so Image.blend_rect works.
func _load_image(path: String) -> Image:
        var img := Image.new()
        var err := img.load(path)
        if err != OK:
                push_warning("rpgmv2godot: cannot load image %s (err %d)" % [path, err])
                return null
        if img.get_format() != Image.FORMAT_RGBA8:
                img.convert(Image.FORMAT_RGBA8)
        return img


## Load a tileset sheet image by name (without .png), cached.
## The tilesetNames index maps A1..A5,B..E (see RPGMVTileCodec).
func get_sheet(sheet_name: String) -> Image:
        if sheet_name == "":
                return null
        if _sheet_cache.has(sheet_name):
                return _sheet_cache[sheet_name]
        var path := img_dir.path_join("tilesets/%s.png" % sheet_name)
        var img: Image = null
        if FileAccess.file_exists(path):
                img = _load_image(path)
        else:
                push_warning("rpgmv2godot: sheet not found: %s" % path)
        _sheet_cache[sheet_name] = img
        return img


## Sheet image for a global tile id of a tileset (null when missing).
func sheet_for_tile(tileset_id: int, tile_id: int) -> Image:
        var t := get_tileset(tileset_id)
        var names: Array = t.get("tilesetNames", [])
        var slot: int = RPGMVTileCodec.sheet_index(tile_id)
        if slot < 0 or slot >= names.size():
                return null
        return get_sheet(str(names[slot]))


## Load a character sheet (img/characters/<name>.png), cached.
func get_character(char_name: String) -> Image:
        if char_name == "":
                return null
        var key := "c:" + char_name
        if _sheet_cache.has(key):
                return _sheet_cache[key]
        var path := img_dir.path_join("characters/%s.png" % char_name)
        var img: Image = null
        if FileAccess.file_exists(path):
                img = _load_image(path)
        else:
                push_warning("rpgmv2godot: character sheet not found: %s" % path)
        _sheet_cache[key] = img
        return img


## Map display name from MapInfos (fallback: "Map<id>").
func map_name(map_id: int) -> String:
        for e in map_infos:
                if e is Dictionary and int(e.get("id", -1)) == map_id:
                        return str(e.get("name", "Map%03d" % map_id))
        return "Map%03d" % map_id


## Tile size (48 for MV/MZ; kept a method for future VX/VX Ace support).
func tile_size() -> int:
        return RPGMVTileCodec.TS


## Release internal caches (sheets and raw jsons).
func clear_caches() -> void:
        _map_cache.clear()
        _tileset_cache.clear()
        _sheet_cache.clear()


## Drop one cached map json (free memory after auditing big projects).
func drop_map(map_id: int) -> void:
        _map_cache.erase(map_id)


## Register a runtime-generated map (RPGMVMapRecipe): makes it visible
## through get_map/map_name so render_map_png/build_map_scene work without
## writing files into the source game. A MapInfos entry is synthesized when
## the id is unknown.
func register_generated_map(map_id: int, map: Dictionary) -> void:
        _map_cache[map_id] = map
        _map_ids.append(map_id)
        _map_ids.sort()
        var known := false
        for e in map_infos:
                if e is Dictionary and int(e.get("id", -1)) == map_id:
                        known = true
                        break
        if not known:
                var max_order := 0
                for e in map_infos:
                        if e is Dictionary:
                                max_order = maxi(max_order, int(e.get("order", 0)))
                map_infos.append({
                        "id": map_id,
                        "name": str(map.get("name", "Map%03d" % map_id)),
                        "order": max_order + 1,
                        "parentId": 0,
                        "scrollX": 400, "scrollY": 300,
                        "expanded": true,
                })
