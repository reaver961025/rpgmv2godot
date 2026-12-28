@tool
extends Node
## RPGMV2Godot - autoload API facade (the "library API" entry point).
##
## This singleton exposes the whole import pipeline as callable methods so a
## CLI (headless), the editor dock (GUI) or an MCP server can drive it
## identically:
##
##   RPGMV2G.open_project("/path/to/mvgame")          -> RPGMVProject
##   RPGMV2G.render_map_png(19, "res://out/M019.png") -> path
##   RPGMV2G.build_tileset(2, "res://out/")           -> TileSet path
##   RPGMV2G.build_map_scene(19, "res://maps/")       -> PackedScene path
##   RPGMV2G.build_map_tree()                         -> RPGMVMapTree
##
## Every feature is implemented in a module under addons/rpgmv2godot/; this
## facade wires them together and keeps the per-frontend code thin.

const VERSION := "0.1.0"

var project: RPGMVProject
var map_tree: RPGMVMapTree
var tile_semantics: RPGMVTileSemantics

signal log_line(level: String, message: String)


func version() -> String:
        return VERSION


## Open an RPG Maker MV/MZ project folder (contains data/ + img/).
## Returns an error string, "" when ok.
func open_project(dir: String) -> String:
        project = RPGMVProject.new()
        var err := project.load_project(dir)
        if err != "":
                _log("error", err)
        return err


func is_project_open() -> bool:
        return project != null and project.data_dir != ""


## Render one map to a PNG. [code]map_id[/code] or [code]map_json_path[/code]
## select the map; [code]out_path[/code] is the destination png.
## Returns the written path or "".
func render_map_png(map_id: int, out_path: String, options: Dictionary = {}) -> String:
        var r := RPGMVMapRenderer.new()
        r.project = project
        if options.has("frame"):
                r.frame = int(options["frame"])
        if options.has("events"):
                r.render_events = bool(options["events"])
        if options.has("shadow_alpha"):
                r.shadow_alpha = float(options["shadow_alpha"])
        if options.has("bg"):
                r.bg = options["bg"]
        var img := r.render_map(map_id)
        if img == null or img.is_empty():
                _log("error", "render_map_png: map %d produced an empty image" % map_id)
                return ""
        DirAccess.make_dir_recursive_absolute(out_path.get_base_dir())
        return r.save_png(img, out_path)


## Render every map of the project into [code]out_dir[/code].
## Returns the list of written paths.
func render_all_maps_png(out_dir: String, options: Dictionary = {}) -> PackedStringArray:
        var out: PackedStringArray = []
        DirAccess.make_dir_recursive_absolute(out_dir)
        for id in project.map_ids():
                var name := _map_file_name(id)
                var path := out_dir.path_join(name + ".png")
                if render_map_png(id, path, options) != "":
                        out.append(path)
                _log("info", "rendered %s" % path)
        return out


## Build the Godot TileSet resource for one MV tileset id: adapted atlas
## PNG + .tres with Godot-native terrains (autotile), optional better-terrain
## metadata, collision polygons and navigation polygons.
## Returns the .tres path or "".
func build_tileset(tileset_id: int, out_dir: String, options: Dictionary = {}) -> String:
        var b := RPGMVTilesetBuilder.new()
        b.project = project
        var path := b.build(tileset_id, out_dir, options)
        _log("info", "tileset %d -> %s" % [tileset_id, path])
        return path


## Build the TileMapLayer-based scene for one map (y-sort + z-index),
## optionally also saving a PNG render. Returns the .tscn path or "".
func build_map_scene(map_id: int, out_dir: String, options: Dictionary = {}) -> String:
        var b := RPGMVMapSceneBuilder.new()
        b.project = project
        var path := b.build(map_id, out_dir, options)
        _log("info", "map %d scene -> %s" % [map_id, path])
        return path


## Build character resources (SpriteFrames or atlas textures) for a
## character sheet name. Returns the resource path or "".
func build_character(char_name: String, out_dir: String, options: Dictionary = {}) -> String:
        var b := RPGMVCharacterBuilder.new()
        b.project = project
        var path := b.build(char_name, out_dir, options)
        _log("info", "character %s -> %s" % [char_name, path])
        return path


## Build (or return cached) the map tree from MapInfos.json.
func build_map_tree() -> RPGMVMapTree:
        map_tree = RPGMVMapTree.new()
        map_tree.build(project)
        return map_tree


# ---------------------------------------------------------------- semantics

## Build the tile semantics catalog for a tileset (cached).
func tile_catalog(tileset_id: int) -> Dictionary:
        if tile_semantics == null:
                tile_semantics = RPGMVTileSemantics.new()
                tile_semantics.project = project
        return tile_semantics.build_catalog(tileset_id)


## Describe one tile by its global MV tile id, in words.
func describe_tile(tileset_id: int, mv_tile_id: int) -> String:
        if tile_semantics == null:
                tile_semantics = RPGMVTileSemantics.new()
                tile_semantics.project = project
        return tile_semantics.describe_tile(tileset_id, mv_tile_id)


## Describe a terrain (autotile group) by name ("A2_07"), in words.
func describe_terrain(tileset_id: int, terrain_name: String) -> String:
        if tile_semantics == null:
                tile_semantics = RPGMVTileSemantics.new()
                tile_semantics.project = project
        return tile_semantics.describe_terrain(tileset_id, terrain_name)


## Search tiles by free text (description/material/sheet/ref).
func search_tiles(tileset_id: int, query: String, limit: int = 40) -> Array:
        if tile_semantics == null:
                tile_semantics = RPGMVTileSemantics.new()
                tile_semantics.project = project
        return tile_semantics.search_tiles(tileset_id, query, limit)


## Export the AI tile vocabulary (markdown) + full catalog (json).
func export_tile_vocabulary(tileset_id: int, out_dir: String) -> Dictionary:
        if tile_semantics == null:
                tile_semantics = RPGMVTileSemantics.new()
                tile_semantics.project = project
        var name := str(project.get_tileset(tileset_id).get("name", "tileset%d" % tileset_id))
        return {
                "vocabulary": tile_semantics.export_vocabulary(tileset_id,
                                out_dir.path_join(name + "_vocabulary.md")),
                "catalog": tile_semantics.export_catalog(tileset_id,
                                out_dir.path_join(name + "_catalog.json")),
        }


## Analyze an existing map into an AI-readable report.
func analyze_map(map_id: int) -> Dictionary:
        var a := RPGMVMapAnalyzer.new()
        a.project = project
        return a.analyze_map(map_id)


## Analyze an existing map and return the human-readable text.
func analyze_map_text(map_id: int) -> String:
        var a := RPGMVMapAnalyzer.new()
        a.project = project
        a.analyze_map(map_id)
        return a.to_text()


## Generate a new map from a text recipe (semantic refs). Returns the map
## Dictionary (registered in the project: render/scene APIs work on it).
func generate_map(recipe: Dictionary) -> Dictionary:
        var r := RPGMVMapRecipe.new()
        r.project = project
        var map := r.generate(recipe)
        _log("info", "recipe -> map %s (%s warnings)" % [str(map.get("name", "?")), str(r.warnings.size())])
        return map


## All transfers (map transition events) of the project:
## [{map_id, event_id, event_name, x, y, target_map, target_x, target_y, ...}]
func find_transfers(map_id: int = -1) -> Array:
        var finder := RPGMVTransitionFinder.new()
        finder.project = project
        return finder.find(map_id)


## Verify a TileSet built by build_tileset against the vendored
## better-terrain plugin (metadata format + solver-readable peering).
## Returns {ok, problems, terrains, tiles_with_bt, invalid_peering, version}.
func verify_better_terrain(tileset_path: String) -> Dictionary:
        if not ResourceLoader.exists(tileset_path):
                _log("error", "verify_better_terrain: missing %s" % tileset_path)
                return {"ok": false, "problems": ["missing file"]}
        var ts := load(tileset_path) as TileSet
        var report: Dictionary = RPGMVBetterTerrainCompat.verify_tileset(ts)
        _log("info", "better-terrain verify: ok=%s terrains=%d" % [report.ok, report.terrains])
        return report


## Paint an area with a terrain by name ("A2_07", "A3_12", ...) using the
## real vendored better-terrain solver on a TileMapLayer that already uses
## a TileSet built by build_tileset. Returns "" when ok.
func bt_paint_area(tm: TileMapLayer, terrain_name: String, area: Rect2i) -> String:
        return RPGMVBetterTerrainCompat.paint_area(tm, terrain_name, area)


## Audit which game assets are used / unused / duplicated.
## Returns the report Dictionary (see RPGMVAssetAuditor header).
func audit_assets(options: Dictionary = {}) -> Dictionary:
        var a := RPGMVAssetAuditor.new()
        a.project = project
        var rep := a.audit(options)
        _log("info", "audit: %d used / %d unused / %d dup groups" % [
                rep.used_count, rep.unused_count, rep.dup_groups.size()])
        return rep


## Build a purged Godot-optimized release bundle. Returns the bundle
## root path or "".
func build_bundle(out_dir: String, options: Dictionary = {}) -> String:
        var b := RPGMVBundleBuilder.new()
        b.project = project
        var path := b.build(out_dir, options)
        for line in b.log_lines:
                _log("info", "bundle: " + line)
        return path


func _log(level: String, msg: String) -> void:
        log_line.emit(level, msg)


func _map_file_name(map_id: int) -> String:
        var nm := project.map_name(map_id)
        var safe := nm.replace("/", " ").replace(":", " ").strip_edges()
        return "M%03d - %s" % [map_id, safe]
