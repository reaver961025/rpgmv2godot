extends SceneTree
## Headless CLI entry: godot --headless --path <project> -s addons/rpgmv2godot/cli/cli.gd -- <args>
## Commands: open <dir> | render <map_id> [--out x.png] | render-all |
## tileset <id> | scene <map_id> | chars <name> | tree

var argv: PackedStringArray = []
var api: Node


func _init() -> void:
        argv = OS.get_cmdline_user_args()
        if argv.is_empty():
                _usage()
                quit(0)
                return
        var cmd: String = argv[0]
        var dir := _arg_after("--project")
        if dir == "":
                dir = _arg_after("open")
        if dir == "":
                dir = "."
        api = load("res://addons/rpgmv2godot/api/rpgmv2godot.gd").new()
        # docs needs no project; serve opens the game only when given
        var needs_project := not (cmd in ["docs", "serve"])
        if cmd == "serve" and dir == ".":
                needs_project = false
        if needs_project:
                var err: String = api.open_project(dir)
                if err != "":
                        print("ERROR open: ", err)
                        quit(1)
                        return
                print("open: ", dir, " (", api.project.map_ids().size(), " maps)")
        elif dir != "." and dir != "":
                var err2: String = api.open_project(dir)
                print("open: ", dir if err2 == "" else err2,
                        " (", api.project.map_ids().size() if err2 == "" else 0, " maps)")
        match cmd:
                "open":
                        print("OK")
                "render":
                        var id := int(_arg_after("render"))
                        var out: String = _arg_after("--out")
                        if out == "":
                                out = "rpgmv_out/Map%03d.png" % id
                        DirAccess.make_dir_recursive_absolute(out.get_base_dir())
                        print("-> ", api.render_map_png(id, out))
                "render-all":
                        var out_dir: String = _arg_after("--out-dir")
                        if out_dir == "": out_dir = "rpgmv_out"
                        var n := 0
                        for p in api.render_all_maps_png(out_dir):
                                n += 1
                        print("rendered ", n)
                "tileset":
                        var id := int(_arg_after("tileset"))
                        print("-> ", api.build_tileset(id, "rpgmv_out/tilesets"))
                "scene":
                        var id := int(_arg_after("scene"))
                        print("-> ", api.build_map_scene(id, "rpgmv_out/scenes"))
                "chars":
                        var name: String = _arg_after("chars")
                        print("-> ", api.build_character(name, "rpgmv_out/characters"))
                "tree":
                        var tree: RPGMVMapTree = api.build_map_tree()
                        print(tree.to_text())
                        print("transfers: ", tree.transfers.size())
                "audit":
                        var rep: Dictionary = api.audit_assets({})
                        print("files: ", rep.total_files, " used: ", rep.used_count,
                                " unused: ", rep.unused_count,
                                " dup_groups: ", rep.dup_groups.size(),
                                " missing: ", rep.missing.size())
                        print("unused bytes: ", rep.unused_bytes,
                                " dup bytes: ", rep.dup_bytes)
                "bundle":
                        var out: String = _arg_after("--out")
                        if out == "":
                                out = "rpgmv_bundle"
                        var maps_arg := _arg_after("--maps")
                        var opts := {}
                        if maps_arg != "":
                                if maps_arg == "all" or maps_arg == "none":
                                        opts["maps"] = maps_arg
                                else:
                                        var ids: Array = []
                                        for part in maps_arg.split(",", false):
                                                ids.append(int(part))
                                        opts["maps"] = ids
                        if _has_flag("--renders"):
                                opts["render_pngs"] = true
                        print("-> ", api.build_bundle(out, opts))
                "describe":
                        var tid := int(_arg_after("describe"))
                        var mv := int(_arg_after("--tile"))
                        if mv == 0:
                                mv = int(_arg_after("--terrain"))
                                var d: String = api.describe_terrain(tid, _arg_after("--terrain"))
                                print(d)
                        else:
                                print(api.describe_tile(tid, mv))
                "search":
                        var tid2 := int(_arg_after("search"))
                        var rest: Array = Array(argv.slice(argv.find("search") + 1))
                        rest = rest.filter(func(a): return not String(a).begins_with("--"))
                        for hit in api.search_tiles(tid2, " ".join(rest)):
                                print("mv:%d %s | %s" % [hit.mv_tile_id, hit.ref, hit.description])
                "analyze":
                        var mid := int(_arg_after("analyze"))
                        print(api.analyze_map_text(mid))
                "docs":
                        var topic: String = _arg_after("docs")
                        if topic == "" or topic == "--":
                                print(RPGMVDocs.index_text())
                        else:
                                var doc: String = RPGMVDocs.get_doc(topic)
                                print(doc if doc != "" else "unknown doc: %s (docs = índice)" % topic)
                "serve":
                        var port := int(_arg_after("--port"))
                        if port == 0:
                                port = 9877
                        var srv: Node = load("res://addons/rpgmv2godot/mcp/mcp_server.gd").new()
                        root.add_child(srv)
                        if not srv.start(port):
                                print("FAIL serve port ", port)
                                quit(1)
                                return
                        print("MCP server listening on 127.0.0.1:", port, "/mcp (Ctrl+C to stop)")
                "recipe":
                        var json_path: String = _arg_after("recipe")
                        var txt := FileAccess.get_file_as_string(json_path)
                        var recipe = JSON.parse_string(txt)
                        if recipe == null:
                                print("FAIL recipe json: ", json_path)
                                quit(1)
                                return
                        var gen: Dictionary = api.generate_map(recipe)
                        if gen.is_empty():
                                print("FAIL generate")
                                quit(1)
                                return
                        var new_id := int(gen["mapId"])
                        print("generated Map%03d %s" % [new_id, gen["name"]])
                        print("-> ", api.render_map_png(new_id, "rpgmv_out/Map%03d_AI.png" % new_id))
                        print("-> ", api.build_map_scene(new_id, "rpgmv_out/scenes"))
                _:
                        _usage()
        if cmd == "serve":
                return  # keep the process alive: the server polls in _process
        quit(0)


func _arg_after(flag: String) -> String:
        for i in argv.size():
                if argv[i] == flag and i + 1 < argv.size():
                        return argv[i + 1]
        return ""


func _has_flag(flag: String) -> bool:
        return flag in argv


func _usage() -> void:
        print("""rpgmv2godot CLI
usage: godot --headless --path <godot-project> -s addons/rpgmv2godot/cli/cli.gd -- <command> [args]
commands:
  open <dir>              open MV/MZ project
  render <id> [--out f]   one map -> png
  render-all [--out-dir d]
  tileset <id>            build tileset .res
  scene <id>              build map .tscn + png
  chars <name>            build character frames
  tree                    print map tree + transitions
  audit                   used/unused/duplicate asset report
  bundle [--out d] [--maps 1,2|all|none] [--renders]
                          purged Godot-optimized release bundle
  describe <ts> --tile <id> | --terrain <name>   tile semantics
  search <ts> <text...>                   search tiles by description
  analyze <map_id>                        AI-readable map analysis
  recipe <file.json>                      generate + render + scene a recipe
  serve [--port 9877]                     MCP HTTP server (JSON-RPC on /mcp)
  docs [tema]                             documentación embebida (índice o tema)
common: --project <dir> to set the source project""")
