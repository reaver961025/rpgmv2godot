@tool
class_name RPGMVBundleBuilder
extends RefCounted
## Builds a purged, Godot-optimized release bundle from an RPG Maker MV/MZ
## project:
##
##   <out>/                    a runnable Godot project AND a slimmed
##     project.godot           MV game (data/img/audio purged of unused)
##     addons/rpgmv2godot/     this addon + better-terrain (vendored dep)
##     addons/better-terrain/
##     img/ audio/ fonts/      only the assets the game references
##     data/ js/plugins.js     full game data (re-importable by this addon)
##     godot_gen/
##       tilesets/*.res .png   generated TileSets (terrains + better-terrain
##                              + collision + navigation)
##       maps/*.tscn           TileMapLayer scenes (y-sort, z-index)
##       characters/*.tres     SpriteFrames resources
##       map_tree.json         map hierarchy + transition graph
##       transfers.json
##       audit.json            the purge report (used/unused/duplicates)
##     README.md
##
## PORTABILITY TRICK: generated resources are staged under
## res://godot_gen/ of the current project and copied verbatim into
## <out>/godot_gen/ — .tres/.tscn reference resources with res:// paths,
## so the same relative layout inside the bundle keeps every reference
## valid once the bundle is opened as its own project.
##
## options:
##   maps: "all" (default) | Array[int] | "none"
##   render_pngs: false (default) — also render each map to godot_gen/maps/*.png
##   include_characters: true — SpriteFrames for every used character sheet
##   keep_unknown_categories: true — keep plugin-dependent custom folders
##   include_tilesets: true
##   project_name: folder name of the bundle by default

const TS := 48

var project: RPGMVProject
var log_lines: PackedStringArray = []
var auditor := RPGMVAssetAuditor.new()
var report: Dictionary = {}

const STAGE := "res://godot_gen"


## Build the bundle. Returns the bundle root path or "".
func build(out_dir: String, options: Dictionary = {}) -> String:
        if project == null:
                push_warning("rpgmv2godot: bundle: project not set")
                return ""
        auditor.project = project
        report = auditor.audit(options)
        log_lines.append("audit: %d used / %d unused files (%s unused)" % [
                report.used_count, report.unused_count,
                auditor._fmt_bytes(report.unused_bytes)])

        out_dir = out_dir.replace("\\", "/").rstrip("/")
        if out_dir == "":
                return ""
        var bundle_name: String = options.get("project_name",
                        out_dir.get_file().to_pascal_case())
        _empty_dir(out_dir)
        DirAccess.make_dir_recursive_absolute(out_dir)

        # ---- 1. purged game assets ------------------------------------------
        var copied := 0
        for rel: String in report["used"]:
                if _copy(project.project_dir.path_join(rel), out_dir.path_join(rel)):
                        copied += 1
        log_lines.append("copied %d used assets (%s)" % [
                copied, auditor._fmt_bytes(report["used_bytes"])])

        # ---- 2. game data + plugins.js ---------------------------------------
        _copy_tree(project.data_dir, out_dir.path_join("data"), func(n): return n.ends_with(".json"))
        var plugins_js := project.project_dir.path_join("js/plugins.js")
        if FileAccess.file_exists(plugins_js):
                DirAccess.make_dir_recursive_absolute(out_dir.path_join("js"))
                _copy(plugins_js, out_dir.path_join("js/plugins.js"))

        # ---- 3. addons (this addon + vendored better-terrain) ------------------
        _copy_tree("res://addons", out_dir.path_join("addons"), func(_n): return true)
        log_lines.append("addons copied")

        # ---- 4. project.godot ----------------------------------------------------
        _write_project_godot(out_dir, bundle_name)

        # ---- 5. stage generated resources ----------------------------------------
        _empty_dir(STAGE)
        var gen := {}
        gen["tilesets"] = _stage_tilesets(options)
        gen["maps"] = _stage_map_scenes(options)
        gen["characters"] = _stage_characters(options, report["used"])
        gen["tree"] = _stage_tree_data()

        # ---- 6. copy godot_gen into the bundle --------------------------------------
        _copy_tree(STAGE, out_dir.path_join("godot_gen"), func(_n): return true)
        log_lines.append("generated: %d tilesets, %d map scenes, %d characters" % [
                gen["tilesets"], gen["maps"], gen["characters"]])

        # ---- 7. audit report + README ----------------------------------------------
        _write_json(out_dir.path_join("godot_gen/audit.json"), _slim_report(report))
        _write_text(out_dir.path_join("README.md"), _bundle_readme(bundle_name, gen))
        log_lines.append("bundle ready: %s" % out_dir)
        return out_dir


# ---------------------------------------------------------------- staging

func _selected_maps(options: Dictionary) -> Array:
        var maps_opt: Variant = options.get("maps", "all")
        if maps_opt is Array:
                return maps_opt
        if str(maps_opt) == "none":
                return []
        var ids: Array = []
        for id in project.map_ids():
                ids.append(id)
        return ids


func _stage_tilesets(options: Dictionary) -> int:
        if not options.get("include_tilesets", true):
                return 0
        DirAccess.make_dir_recursive_absolute(STAGE.path_join("tilesets"))
        var ids := {}
        for m in _selected_maps(options):
                ids[int(project.get_map(m).get("tilesetId", 0))] = true
        if ids.is_empty():
                return 0
        var n := 0
        for tid in ids.keys():
                var b := RPGMVTilesetBuilder.new()
                b.project = project
                var path := b.build(int(tid), STAGE.path_join("tilesets"), options)
                if path != "":
                        n += 1
        return n


func _stage_map_scenes(options: Dictionary) -> int:
        var maps := _selected_maps(options)
        if maps.is_empty():
                return 0
        var out := STAGE.path_join("maps")
        DirAccess.make_dir_recursive_absolute(out)
        var tileset_paths := _tileset_resource_paths()
        var n := 0
        for map_id in maps:
                var m := project.get_map(int(map_id))
                if m.is_empty():
                        continue
                var ts_id := int(m.get("tilesetId", 0))
                var b := RPGMVMapSceneBuilder.new()
                b.project = project
                var opts := {
                        "tileset_res": tileset_paths.get(ts_id, ""),
                        "png": options.get("render_pngs", false),
                        "include_events": true,
                }
                if b.build(int(map_id), out, opts) != "":
                        n += 1
        return n


func _stage_characters(options: Dictionary, used: Dictionary) -> int:
        if not options.get("include_characters", true):
                return 0
        var out := STAGE.path_join("characters")
        DirAccess.make_dir_recursive_absolute(out)
        var names := {}
        for rel: String in used:
                if rel.begins_with("img/characters/") and rel.ends_with(".png"):
                        names[rel.get_file().get_basename()] = true
        var n := 0
        for char_name in names.keys():
                var b := RPGMVCharacterBuilder.new()
                b.project = project
                if b.build(str(char_name), out, {}) != "":
                        n += 1
        return n


func _stage_tree_data() -> int:
        var tree := RPGMVMapTree.new()
        tree.build(project)
        _write_json(STAGE.path_join("map_tree.json"), tree.serialize())
        _write_json(STAGE.path_join("transfers.json"), tree.transfers)
        return 1


func _tileset_resource_paths() -> Dictionary:
        var out := {}
        var dir := STAGE.path_join("tilesets")
        var da := DirAccess.open(dir)
        if da == null:
                return out
        for tid in project.tilesets:
                if tid is Dictionary:
                        var id := int(tid.get("id", -1))
                        var nm: String = _sanitize(str(tid.get("name", "")))
                        var path := dir.path_join(nm + ".res")
                        if FileAccess.file_exists(path):
                                out[id] = path
        return out


# ---------------------------------------------------------------- files

func _write_project_godot(out_dir: String, bundle_name: String) -> void:
        var txt := """; Engine configuration file.
config_version=5

[application]

config/name=\"%s\"
config/features=PackedStringArray(\"4.4\")

[autoload]

BetterTerrain=\"*res://addons/better-terrain/BetterTerrain.gd\"
RPGMV2G=\"*res://addons/rpgmv2godot/api/rpgmv2godot.gd\"

[editor_plugins]

enabled=PackedStringArray(\"res://addons/better-terrain/plugin.cfg\", \"res://addons/rpgmv2godot/plugin.cfg\")

[rendering]

renderer/rendering_method=\"gl_compatibility\"
""" % bundle_name
        _write_text(out_dir.path_join("project.godot"), txt)


func _bundle_readme(bundle_name: String, gen: Dictionary) -> String:
        return """# %s — bundle Godot (rpgmv2godot)

Proyecto Godot 4 listo para abrir, generado desde un proyecto RPG Maker MV/MZ
con el addon rpgmv2godot. Contiene:

- `img/`, `audio/`, `fonts/` — SOLO los assets que el juego referencia
  (purga de no usados y de duplicados detectada por el auditor).
- `data/`, `js/plugins.js` — los datos del juego originales (reimportables).
- `addons/` — rpgmv2godot + better-terrain (dependencia incluida).
- `godot_gen/tilesets/` — TileSets con terrenos nativos + better-terrain,
  colisiones y navegación.
- `godot_gen/maps/` — escenas TileMapLayer (y-sort, z-index, eventos).
- `godot_gen/characters/` — SpriteFrames por hoja de personajes.
- `godot_gen/map_tree.json`, `transfers.json` — árbol de mapas y transiciones.
- `godot_gen/audit.json` — informe de la purga de assets.

Generado: %d tilesets, %d escenas, %d personajes.
Abre este proyecto en Godot 4.4+, activa los plugins si se te pide, y ejecuta.
El autoload RPGMV2G expone toda la API de importación (ver README del addon).
""" % [bundle_name, gen.get("tilesets", 0), gen.get("maps", 0), gen.get("characters", 0)]


func _slim_report(r: Dictionary) -> Dictionary:
        return {
                "game_dir": r.get("game_dir"),
                "total_files": r.get("total_files"),
                "total_bytes": r.get("total_bytes"),
                "used_count": r.get("used_count"),
                "used_bytes": r.get("used_bytes"),
                "unused_count": r.get("unused_count"),
                "unused_bytes": r.get("unused_bytes"),
                "unused": r.get("unused"),
                "missing": r.get("missing"),
                "dup_groups": r.get("dup_groups"),
                "dup_bytes": r.get("dup_bytes"),
                "categories": r.get("categories"),
        }


func _write_json(path: String, data: Variant) -> void:
        _write_text(path, JSON.stringify(data, "\t", false))


func _write_text(path: String, text: String) -> void:
        DirAccess.make_dir_recursive_absolute(path.get_base_dir())
        var f := FileAccess.open(path, FileAccess.WRITE)
        if f:
                f.store_string(text)
                f.close()


func _copy(src: String, dst: String) -> bool:
        if not FileAccess.file_exists(src):
                return false
        DirAccess.make_dir_recursive_absolute(dst.get_base_dir())
        return DirAccess.copy_absolute(src, dst) == OK


func _copy_tree(src: String, dst: String, filter_fn: Callable) -> void:
        if not DirAccess.dir_exists_absolute(src):
                push_warning("rpgmv2godot: bundle: missing folder %s" % src)
                return
        var da := DirAccess.open(src)
        if da == null:
                return
        da.list_dir_begin()
        var name := da.get_next()
        while name != "":
                if name.begins_with("."):
                        name = da.get_next()
                        continue
                var s := src.path_join(name)
                var d := dst.path_join(name)
                if da.current_is_dir():
                        _copy_tree(s, d, filter_fn)
                elif filter_fn.call(name):
                        _copy(s, d)
                name = da.get_next()
        da.list_dir_end()


func _empty_dir(path: String) -> void:
        if not DirAccess.dir_exists_absolute(path):
                return
        var da := DirAccess.open(path)
        if da == null:
                return
        da.list_dir_begin()
        var name := da.get_next()
        while name != "":
                if name.begins_with("."):
                        name = da.get_next()
                        continue
                var full := path.path_join(name)
                if da.current_is_dir():
                        _empty_dir(full)
                else:
                        da.remove(full)
                name = da.get_next()
        da.list_dir_end()
        if path != ProjectSettings.globalize_path("res://"):
                da.remove(path)


func _sanitize(name: String) -> String:
        var out := ""
        for c in name.strip_edges():
                if c.is_valid_identifier() or c == "_" or c == "-" or (c >= "0" and c <= "9"):
                        out += c
                elif c == " ":
                        out += "_"
        return out if out != "" else "Tileset"
