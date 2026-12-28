@tool
class_name RPGMVAssetAuditor
extends RefCounted
## Audit which RPG Maker MV/MZ assets a game actually uses, find unused and
## duplicated files, and produce a report that RPGMVBundleBuilder consumes to
## emit a purged, Godot-optimized release.
##
## REFERENCE SCAN (what the engine + plugins can ever load):
##   Tilesets.json    tilesetNames[0..8]                -> img/tilesets
##   Actors.json      characterName/faceName/battlerName -> img/characters, img/faces, img/sv_actors
##   Enemies.json     battlerName                       -> img/enemies
##   Animations.json  animation1Name/2Name + sound      -> img/animations, audio/se
##   System.json      title1/2Name, battleback1/2Name,
##                   vehicle characterName + bgm, sounds, *Me/*Bgm   -> images + audio
##   MapXXX.json      bgm/bgs, parallaxName, events[].pages[].image
##   Event commands (maps, CommonEvents, Troops):
##     101 ShowText        parameters[0]                    -> img/faces
##     134 ChangeBattleback parameters[1],[2]               -> img/battlebacks1/2
##     231 ShowPicture     parameters[1]                    -> img/pictures
##     241/245/249/250 PlayBGM/BGS/ME/SE parameters[0].name -> audio/bgm/bgs/me/se
##     322 ChangeActorImages parameters[1],[3],[5]         -> characters/faces/sv_actors
##     281-283 ChangeVehicleImage parameters[1]            -> img/characters
##   plus a generic deep scan for image/audio marker keys (movement routes,
##     MZ extras, custom data).
##   plugins.js + data note fields: quoted strings that resolve to real
##     files (relative paths, or unique basenames) count as used —
##     plugin-driven custom folders (img/ui, img/weather, ...) survive.
##
## ENGINE-REQUIRED (never "unused"): img/system, fonts, movies folder as a
## whole (referenced by name at runtime only).
##
## DUPLICATES: identical content (MD5) groups; RPG Maker games often ship
## the same image under several names or copies of the RTP.
##
## Resulting report Dictionary:
##   { used: {relpath: true}, used_count, missing: [cat/name...],
##     unused: [relpath...], unused_bytes, dup_groups: [[relpath...]...],
##     dup_bytes, categories: {cat: {files, used, unused, bytes}},
##     keep: [relpath...] (engine/plugin-required), totals }

const AUDIO_EXTS := ["ogg", "m4a", "mp3", "wav", "opus"]
const AUDIO_BY_CODE := {241: "bgm", 245: "bgs", 249: "me", 250: "se"}

const IMAGE_MARKER := {
        "characterName": "characters",
        "faceName": "faces",
        "animation1Name": "animations",
        "animation2Name": "animations",
        "parallaxName": "parallaxes",
        "pictureName": "pictures",
        "title1Name": "titles1",
        "title2Name": "titles2",
        "battleback1Name": "battlebacks1",
        "battleback2Name": "battlebacks2",
        "battlerName": "sv_actors",
}

const IMG_ROOTS := ["img", "audio", "movies", "fonts"]

var project: RPGMVProject
var report: Dictionary = {}

## Optional progress callback (stage: String) for CLI/MCP/test instrumentation.
signal progress(stage: String, detail: String)


## Run the audit. [code]options[/code]: {hash_duplicates: true (default),
## keep_unknown_categories: true (default — plugin-dependent custom folders
## are kept), include_maps: true (default; event-command scanning)}.
func audit(options: Dictionary = {}) -> Dictionary:
        var used := {}            # "img/cat/name" (no extension) -> true
        var missing := {}         # "img/cat/name" -> true (referenced, absent)
        var keep := {}            # relpaths always kept (engine categories)

        # ---- data JSONs -------------------------------------------------------
        for base in RPGMVProject.DATA_FILES:
                if base == "Map":
                        continue
                progress.emit("data", base)
                var data := _read_json_array("data/%s.json" % base)
                _scan_value(data, base, used, missing)
        if options.get("include_maps", true):
                progress.emit("maps", "begin")
                for map_id in project.map_ids():
                        var m := project.get_map(map_id)
                        _scan_value(m.get("events", []), "Map", used, missing)
                        if m.has("bgm"):
                                _audio_ref(m["bgm"], "bgm", used, missing)
                        if m.has("bgs"):
                                _audio_ref(m["bgs"], "bgs", used, missing)
                        if str(m.get("parallaxName", "")) != "":
                                _mark("img/parallaxes", str(m["parallaxName"]), used, missing)
                        project.drop_map(map_id)  # keep memory flat on big games

        # ---- plugins.js + plugin parameters -----------------------------------
        progress.emit("plugins", "begin")
        _scan_plugins_js(used, keep, options)

        # ---- file inventory ------------------------------------------------------
        progress.emit("inventory", "begin")
        var inventory := _inventory()   # relpath -> size_bytes
        for rel in inventory:
                if _engine_category_of(rel) != "":
                        keep[rel] = true

        # ---- classify --------------------------------------------------------------
        var unused: Array = []
        var used_files: Dictionary = {}
        var cat_stats := {}
        for rel in inventory:
                var cat := _category_of(rel)
                var stem := _stem(rel)
                var is_used: bool = used.has("img/%s/%s" % [cat, stem]) \
                                or used.has("audio/%s/%s" % [cat, stem]) \
                                or used.has("%s/%s" % [cat, stem]) \
                                or keep.has(rel) \
                                or (options.get("keep_unknown_categories", true)
                                        and _is_unknown_category(cat))
                if cat == "movies":
                        is_used = true  # runtime-referenced by name only
                if is_used:
                        used_files[rel] = true
                else:
                        unused.append(rel)
                if not cat_stats.has(cat):
                        cat_stats[cat] = {"files": 0, "used": 0, "unused": 0, "bytes": 0}
                var st: Dictionary = cat_stats[cat]
                st["files"] += 1
                st["bytes"] += int(inventory[rel])
                if is_used:
                        st["used"] += 1
                else:
                        st["unused"] += 1
        unused.sort()

        # ---- duplicates -------------------------------------------------------------
        progress.emit("hash", "begin")
        var dup_groups: Array = []
        var dup_bytes := 0
        if options.get("hash_duplicates", true):
                var by_hash := {}
                for rel in used_files:
                        var h := FileAccess.get_md5(project.project_dir.path_join(rel))
                        if h == "":
                                continue
                        if not by_hash.has(h):
                                by_hash[h] = []
                        by_hash[h].append(rel)
                for h in by_hash:
                        var group: Array = by_hash[h]
                        if group.size() > 1:
                                group.sort()
                                dup_groups.append(group)
                                for rel in group:
                                        dup_bytes += int(inventory[rel])
                dup_groups.sort_custom(func(a, b): return a[0] < b[0])

        # ---- referenced but missing ---------------------------------------------------
        var missing_list: Array = missing.keys()
        missing_list.sort()

        var used_bytes := 0
        var total_bytes := 0
        for rel in inventory:
                total_bytes += int(inventory[rel])
                if used_files.has(rel):
                        used_bytes += int(inventory[rel])

        report = {
                "used": used_files,
                "used_count": used_files.size(),
                "used_bytes": used_bytes,
                "unused": unused,
                "unused_count": unused.size(),
                "unused_bytes": _sum_bytes(inventory, unused),
                "total_files": inventory.size(),
                "total_bytes": total_bytes,
                "missing": missing_list,
                "dup_groups": dup_groups,
                "dup_bytes": dup_bytes,
                "categories": cat_stats,
                "keep": keep.keys(),
                "game_dir": project.project_dir,
        }
        return report


## Human-readable report (per-category table + duplicate groups).
func to_text() -> String:
        var r := report
        if r.is_empty():
                return "audit not run"
        var out := "ASSET AUDIT — %s\n" % r.game_dir
        out += "files: %d (%s) | used: %d (%s) | unused: %d (%s)\n" % [
                r.total_files, _fmt_bytes(r.total_bytes),
                r.used_count, _fmt_bytes(r.used_bytes),
                r.unused_count, _fmt_bytes(r.unused_bytes)]
        out += "duplicates: %d groups (%s recoverable)\n" % [r.dup_groups.size(), _fmt_bytes(r.dup_bytes)]
        out += "referenced but missing: %d\n\n" % r.missing.size()
        var cats: Array = r.categories.keys()
        cats.sort()
        out += "%-18s %8s %8s %8s %10s\n" % ["category", "files", "used", "unused", "bytes"]
        for cat in cats:
                var st: Dictionary = r.categories[cat]
                out += "%-18s %8d %8d %8d %10s\n" % [cat, st.files, st.used, st.unused,
                                _fmt_bytes(st.bytes)]
        if not r.missing.is_empty():
                out += "\nmissing references:\n"
                for m in r.missing.slice(0, 20):
                        out += "  ! %s\n" % m
        if not r.dup_groups.is_empty():
                out += "\nduplicate groups (identical MD5):\n"
                for g in r.dup_groups.slice(0, 15):
                        out += "  = %s\n" % ", ".join(g)
        return out


# ------------------------------------------------------------------ scan

func _scan_value(value, file_hint: String, used: Dictionary, missing: Dictionary) -> void:
        match typeof(value):
                TYPE_ARRAY:
                        for v in value:
                                _scan_value(v, file_hint, used, missing)
                TYPE_DICTIONARY:
                        # event command?
                        if value.has("code") and value.has("parameters"):
                                _scan_command(value, used, missing)
                        for key in value:
                                var v = value[key]
                                var k := str(key)
                                # image markers
                                if IMAGE_MARKER.has(k) and v is String and v != "":
                                        var cat: String = IMAGE_MARKER[k]
                                        if file_hint == "Enemies" and k == "battlerName":
                                                cat = "enemies"
                                        _mark("img/" + cat, v, used, missing)
                                        continue
                                # audio objects {name, volume, pitch, pan}
                                if v is Dictionary and _is_audio_obj(v):
                                        var acat := _audio_category(k)
                                        _audio_ref(v, acat, used, missing)
                                        continue
                                if k == "tilesetNames" and v is Array:
                                        for nm in v:
                                                if str(nm) != "":
                                                        _mark("img/tilesets", str(nm), used, missing)
                                        continue
                                if k == "sounds" and v is Array:
                                        for snd in v:
                                                if snd is Dictionary:
                                                        _audio_ref(snd, "se", used, missing)
                                        continue
                                _scan_value(v, file_hint, used, missing)


func _scan_command(cmd: Dictionary, used: Dictionary, missing: Dictionary) -> void:
        var code := int(cmd.get("code", 0))
        var params: Array = cmd.get("parameters", [])
        match code:
                101:
                        if params.size() > 0 and str(params[0]) != "":
                                _mark("img/faces", str(params[0]), used, missing)
                134:
                        if params.size() > 2:
                                _mark("img/battlebacks1", str(params[1]), used, missing)
                                _mark("img/battlebacks2", str(params[2]), used, missing)
                231:
                        if params.size() > 1 and str(params[1]) != "":
                                _mark("img/pictures", str(params[1]), used, missing)
                241, 245, 249, 250:
                        if params.size() > 0 and params[0] is Dictionary:
                                _audio_ref(params[0], AUDIO_BY_CODE[code], used, missing)
                322:
                        if params.size() > 5:
                                _mark("img/characters", str(params[1]), used, missing)
                                _mark("img/faces", str(params[3]), used, missing)
                                _mark("img/sv_actors", str(params[5]), used, missing)
                281, 282, 283:
                        if params.size() > 1:
                                _mark("img/characters", str(params[1]), used, missing)


## plugins.js: parse the $plugins array and resolve parameter strings that
## point to existing files (plugin custom assets: img/ui, weather, ...).
## Bare names resolve when a file with that stem exists.
func _scan_plugins_js(used: Dictionary, keep: Dictionary, _options: Dictionary) -> void:
        var path := project.project_dir.path_join("js/plugins.js")
        if not FileAccess.file_exists(path):
                return
        var txt := FileAccess.get_file_as_string(path)
        var m := txt.find("[")
        var n := txt.rfind("]")
        if m < 0 or n < 0:
                return
        var parsed = JSON.parse_string(txt.substr(m, n - m + 1))
        if parsed == null:
                return
        var stems := _inventory_stems()
        for plugin in parsed:
                if not (plugin is Dictionary):
                        continue
                var params = plugin.get("parameters", {})
                _collect_strings(params, 0, func(s: String) -> void:
                        _resolve_candidate(s, used, stems))


func _collect_strings(value, depth: int, fn: Callable) -> void:
        if depth > 8:
                return
        match typeof(value):
                TYPE_STRING:
                        var s := str(value).strip_edges()
                        if s != "" and s.length() < 300:
                                fn.call(s)
                TYPE_ARRAY:
                        for v in value:
                                _collect_strings(v, depth + 1, fn)
                TYPE_DICTIONARY:
                        for k in value:
                                _collect_strings(value[k], depth + 1, fn)


## Resolve a candidate string from plugin parameters / notes to real files:
## 1. an existing relative path ("img/ui/foo.png", "audio/se/bar.ogg", with
##    extension inferred when missing), or
## 2. a file with that basename in the inventory ("foo.png", "foo").
## Unresolvable strings are ignored (never mark anything unused on the
## basis of a failed guess).
func _resolve_candidate(s: String, used: Dictionary, stems: Dictionary) -> void:
        if s == "":
                return
        if s.contains("/"):
                for ext in ["", ".png", ".ogg", ".m4a", ".mp3", ".wav"]:
                        var rel: String = s if str(ext) == "" else s + str(ext)
                        if FileAccess.file_exists(project.project_dir.path_join(rel)):
                                used[rel] = true
                                return
        var base := s.get_file()
        if base.contains("."):
                if stems.has(base):
                        for rel in stems[base]:
                                used[rel] = true
        else:
                for ext in [".png", ".ogg", ".m4a", ".mp3", ".wav"]:
                        if stems.has(base + ext):
                                for rel in stems[base + ext]:
                                        used[rel] = true


# ------------------------------------------------------------------ helpers

func _mark(cat_path: String, name: String, used: Dictionary, missing: Dictionary) -> void:
        if name == "":
                return
        var key := "%s/%s" % [cat_path, name]
        used[key] = true
        if not _exists_stem(cat_path, name):
                missing[key] = true


func _audio_ref(obj: Dictionary, cat: String, used: Dictionary, missing: Dictionary) -> void:
        var name := str(obj.get("name", ""))
        if name == "" or name == "(OFF)" or name == "(omit)":
                return
        _mark("audio/" + cat, name, used, missing)


func _is_audio_obj(v: Dictionary) -> bool:
        if not v.has("name"):
                return false
        return v.has("volume") or v.has("pitch") or v.has("pan")


func _audio_category(key_name: String) -> String:
        var k := key_name.to_lower()
        if k.contains("bgm"):
                return "bgm"
        if k.contains("bgs"):
                return "bgs"
        if k.contains("me"):
                return "me"
        return "se"


func _read_json_array(rel: String) -> Variant:
        return project._read_json(project.project_dir.path_join(rel), [])


func _inventory() -> Dictionary:
        var out := {}
        for root in IMG_ROOTS:
                var dir := project.project_dir.path_join(root)
                if not DirAccess.dir_exists_absolute(dir):
                        continue
                _walk(dir, root, out)
        return out


func _walk(dir: String, prefix: String, out: Dictionary) -> void:
        var da := DirAccess.open(dir)
        if da == null:
                return
        da.list_dir_begin()
        var name := da.get_next()
        while name != "":
                if name.begins_with("."):
                        name = da.get_next()
                        continue
                var rel := "%s/%s" % [prefix, name]
                var full := dir.path_join(name)
                if da.current_is_dir():
                        _walk(full, rel, out)
                else:
                        var f := FileAccess.open(full, FileAccess.READ)
                        if f:
                                out[rel] = f.get_length()
                                f.close()
                name = da.get_next()
        da.list_dir_end()


var _stem_cache: Dictionary = {}


func _inventory_stems() -> Dictionary:
        if not _stem_cache.is_empty():
                return _stem_cache
        var stems := {}
        for rel in _inventory():
                var base: String = str(rel).get_file()
                if not stems.has(base):
                        stems[base] = []
                stems[base].append(rel)
        _stem_cache = stems
        return stems


func _category_of(rel: String) -> String:
        # "img/tilesets/Foo.png" -> "tilesets"; "audio/bgm/x.ogg" -> "bgm"
        var parts := rel.split("/", false, 3)
        if parts.size() >= 3 and (parts[0] == "img" or parts[0] == "audio"):
                return parts[1]
        return rel.get_base_dir()


func _engine_category_of(rel: String) -> String:
        if rel.begins_with("img/system/") or rel.begins_with("fonts/") or rel.begins_with("movies/"):
                return rel.get_base_dir()
        return ""


func _is_unknown_category(cat: String) -> bool:
        return not cat in ["tilesets", "characters", "faces", "enemies", "sv_actors",
                        "sv_enemies", "animations", "parallaxes", "pictures",
                        "battlebacks1", "battlebacks2", "titles1", "titles2",
                        "system", "bgm", "bgs", "me", "se"]


func _stem(rel: String) -> String:
        var base := rel.get_file()
        var dot := base.rfind(".")
        return base.substr(0, dot) if dot > 0 else base


func _exists_stem(cat_path: String, name: String) -> bool:
        var dir := project.project_dir.path_join(cat_path)
        if not DirAccess.dir_exists_absolute(dir):
                return false
        if FileAccess.file_exists(dir.path_join(name + ".png")):
                return true
        for ext in AUDIO_EXTS:
                if FileAccess.file_exists(dir.path_join(name + "." + ext)):
                        return true
        return false


func _sum_bytes(inventory: Dictionary, rels: Array) -> int:
        var total := 0
        for rel in rels:
                total += int(inventory.get(rel, 0))
        return total


func _fmt_bytes(n: int) -> String:
        if n >= 1024 * 1024 * 1024:
                return "%.2f GB" % (float(n) / (1024.0 * 1024.0 * 1024.0))
        if n >= 1024 * 1024:
                return "%.1f MB" % (float(n) / (1024.0 * 1024.0))
        if n >= 1024:
                return "%.1f KB" % (float(n) / 1024.0)
        return "%d B" % n
