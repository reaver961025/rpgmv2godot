@tool
class_name RPGMVMapAnalyzer
extends RefCounted
## Analyzes an existing RPG Maker MV/MZ map into text an AI agent (without
## image understanding) can fully understand: per-layer terrain usage with
## semantic descriptions, per-cell material ASCII maps, event inventory and
## transitions. The reverse of RPGMVMapRecipe.

var project: RPGMVProject
var semantics: RPGMVTileSemantics
var analysis: Dictionary = {}


## Analyze [code]map_id[/code]. Returns the analysis Dictionary:
##   {map: {id,name,width,height,tileset,tileset_name},
##    layers: [{layer, coverage, terrains: [{ref, cells, description}],
##              top_tiles: [...], ascii: "wggg..."}],
##    shadow_cells, region_tags, events: [...], transitions: [...]}
func analyze_map(map_id: int) -> Dictionary:
        if project == null:
                return {}
        var m := project.get_map(map_id)
        if m.is_empty():
                return {}
        semantics = semantics if semantics != null else RPGMVTileSemantics.new()
        semantics.project = project
        var w := int(m.get("width", 0))
        var h := int(m.get("height", 0))
        var tileset_id := int(m.get("tilesetId", 0))
        var tileset := project.get_tileset(tileset_id)
        var catalog := semantics.build_catalog(tileset_id)
        var flags: Array = tileset.get("flags", [])
        var data: Array = m.get("data", [])
        var size := w * h
        if data.size() < size * 6:
                return {}

        # tile lookup: mv id -> tile entry (built once from the catalog)
        var by_id := {}
        for t in catalog.get("tiles", []):
                by_id[int(t["mv_tile_id"])] = t

        var layers: Array = []
        var shadow_cells := 0
        var region_tags := {}
        for layer in 4:
                var usage := {}        # terrain ref -> count
                var plain_top := {}   # plain ref -> count
                var ascii := ""
                var filled := 0
                for y in h:
                        for x in w:
                                var t: int = int(data[layer * size + y * w + x])
                                if t <= 0:
                                        ascii += "."
                                        continue
                                filled += 1
                                var entry: Dictionary = by_id.get(t, {})
                                if not entry.is_empty():
                                        if int(entry.get("kind", -1)) >= 0:
                                                usage[str(entry["ref"])] = usage.get(str(entry["ref"]), 0) + 1
                                        else:
                                                plain_top[str(entry["ref"])] = plain_top.get(str(entry["ref"]), 0) + 1
                                ascii += _ascii_char(entry)
                        ascii += "\n"
                var terrains_out: Array = []
                for ref in usage:
                        var desc := semantics.describe_terrain(tileset_id, ref)
                        terrains_out.append({
                                "ref": ref, "cells": usage[ref],
                                "description": desc if desc != "" else "terrain " + ref,
                        })
                terrains_out.sort_custom(func(a, b): return a.cells > b.cells)
                var plains_out: Array = []
                for ref in plain_top:
                        plains_out.append({"ref": ref, "cells": plain_top[ref]})
                plains_out.sort_custom(func(a, b): return a.cells > b.cells)
                layers.append({
                        "layer": layer,
                        "coverage": float(filled) / float(size),
                        "terrains": terrains_out,
                        "top_tiles": plains_out.slice(0, 12),
                        "ascii": ascii,
                })
        for i in size:
                if int(data[4 * size + i]) != 0:
                        shadow_cells += 1
                var region := int(data[5 * size + i])
                if region > 0:
                        region_tags[region] = region_tags.get(region, 0) + 1

        var events: Array = []
        for e in m.get("events", []):
                if not (e is Dictionary) or e.is_empty():
                        continue
                var img: Dictionary = {}
                var pages: Array = e.get("pages", [])
                if not pages.is_empty() and pages[0] is Dictionary:
                        img = pages[0].get("image", {})
                var transfers: Array = []
                for p in pages:
                        if p is Dictionary:
                                for cmd in p.get("list", []):
                                        if cmd is Dictionary and int(cmd.get("code", 0)) == 201:
                                                var prm: Array = cmd.get("parameters", [])
                                                if prm.size() >= 3:
                                                        transfers.append({
                                                                "map": int(prm[1]),
                                                                "x": int(prm[2]), "y": int(prm[3]),
                                                        })
                events.append({
                        "id": int(e.get("id", 0)),
                        "name": str(e.get("name", "")),
                        "x": int(e.get("x", 0)), "y": int(e.get("y", 0)),
                        "character": str(img.get("characterName", "")),
                        "character_index": int(img.get("characterIndex", 0)),
                        "direction": int(img.get("direction", 2)),
                        "transfers": transfers,
                })

        analysis = {
                "map": {
                        "id": map_id,
                        "name": project.map_name(map_id),
                        "width": w, "height": h,
                        "tileset": tileset_id,
                        "tileset_name": str(tileset.get("name", "")),
                },
                "layers": layers,
                "shadow_cells": shadow_cells,
                "region_tags": region_tags,
                "events": events,
        }
        return analysis


## Human/AI-readable report of the analysis.
func to_text() -> String:
        if analysis.is_empty():
                return "analysis not run"
        var a := analysis
        var m: Dictionary = a["map"]
        var out := "MAP %03d — %s\n" % [m.id, m.name]
        out += "size: %dx%d | tileset: %d (%s)\n\n" % [m.width, m.height, m.tileset, m.tileset_name]
        for l in a["layers"]:
                out += "LAYER %d (coverage %.0f%%)\n" % [l.layer, l.coverage * 100.0]
                for t in (l.terrains as Array).slice(0, 10):
                        out += "  %-8s %4d cells — %s\n" % [t.ref, t.cells, t.description]
                for t in l.top_tiles:
                        out += "  %-8s %4d cells (plain tile)\n" % [t.ref, t.cells]
                out += "\n"
        if not (a["events"] as Array).is_empty():
                out += "EVENTS (%d)\n" % a.events.size()
                for e in a["events"]:
                        var line := "  EV%03d %-20s @(x%d,y%d) char=%s" % [
                                        e.id, e.name, e.x, e.y,
                                        e.character if e.character != "" else "-"]
                        if not (e.transfers as Array).is_empty():
                                var targets: Array = []
                                for t in e.transfers:
                                        targets.append("-> map %d @(x%d,y%d)" % [t.map, t.x, t.y])
                                line += "  " + " ".join(targets)
                        out += line + "\n"
        if int(a["shadow_cells"]) > 0:
                out += "\nshadow cells: %d\n" % int(a["shadow_cells"])
        if not (a["region_tags"] as Dictionary).is_empty():
                out += "region tags: %s\n" % str(a["region_tags"])
        return out


## The per-layer ASCII material maps (AI-friendly compact visualization).
func ascii_layers() -> String:
        if analysis.is_empty():
                return ""
        var out := ""
        for l in analysis["layers"]:
                out += "LAYER %d materials:\n%s\n" % [l.layer, l.ascii]
        return out


func _ascii_char(entry: Dictionary) -> String:
        if entry.is_empty():
                return "."
        var mat := str(entry.get("material", "?"))
        match mat:
                "water": return "w"
                "grass": return "g"
                "earth": return "e"
                "fire": return "f"
                "magic": return "m"
                "dark": return "D"
                "light": return "L"
                "stone": return "s"
                "wood": return "o"
                "transparent": return "t"
                "neutral": return "n"
        return "?"
