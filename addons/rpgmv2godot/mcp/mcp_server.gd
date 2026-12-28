@tool
class_name RPGMVMCPServer
extends Node
## MCP (Model Context Protocol) HTTP server in pure GDScript — lets an AI
## agent drive the whole rpgmv2godot pipeline over JSON-RPC 2.0 / HTTP.
##
## Transport: Streamable HTTP without SSE (POST JSON-RPC to /mcp or /;
## GET /mcp -> 405 as the spec allows when no SSE is offered). Session id
## returned on initialize (Mcp-Session-Id header) but not required.
##
## Protocol: JSON-RPC 2.0 — initialize, notifications/* (202 Accepted),
## ping, tools/list, tools/call, resources/list, resources/read,
## prompts/list, prompts/get.
##
## Start it with the CLI `serve` command, the editor dock button, or
## standalone: godot --headless -s addons/rpgmv2godot/mcp/mcp_server_main.gd
##
## The tools expose the complete autoload API (render, tilesets, scenes,
## characters, tree, audit, bundle, semantics, recipes, analysis) so an
## agent can both READ a project (analyze maps, describe tiles) and WRITE
## one (generate maps from text recipes) without any image capability.

const HTTP_SERVER := preload("res://addons/rpgmv2godot/mcp/http_server.gd")
const API_SCRIPT := "res://addons/rpgmv2godot/api/rpgmv2godot.gd"
const PROTOCOL_VERSION := "2025-06-18"
const OUT_DIR := "res://mcp_out"

var port: int = 9877
var bind_address: String = "127.0.0.1"
var session_id := ""
var http: Node
var api: Node
var started_at: int = 0

signal server_started(port: int)
signal server_stopped()


func start(p_port: int = -1) -> bool:
        if p_port >= 0:
                port = p_port
        if http != null:
                return true  # already running
        http = HTTP_SERVER.new()
        http.handler = Callable(self, "_on_http_request")
        add_child(http)
        if not http.start(port):
                http.queue_free()
                http = null
                return false
        if session_id == "":
                session_id = _uuid()
        started_at = Time.get_ticks_msec()
        server_started.emit(port)
        return true


func stop() -> void:
        if http != null:
                http.stop()
                http.queue_free()
                http = null
        server_stopped.emit()


func is_running() -> bool:
        return http != null and http.running


func http_requests_served() -> int:
        return http.requests_served if http != null else 0


## Make sure an API instance exists (autoload in the editor, detached here).
func _ensure_api() -> Node:
        if api != null:
                return api
        if Engine.has_singleton("RPGMV2G"):
                api = Engine.get_singleton("RPGMV2G")
        else:
                api = load(API_SCRIPT).new()
                add_child(api)
        return api


# ---------------------------------------------------------------- http entry

func _on_http_request(method: String, path: String, headers: Dictionary,
                body: String) -> Dictionary:
        if not (path == "/mcp" or path == "/"):
                return _json_response(404, {"error": "not found: %s (use /mcp)" % path}, headers)
        match method:
                "POST":
                        return _handle_jsonrpc(body, headers)
                "GET":
                        return _json_response(405, {"error": "SSE not supported; POST JSON-RPC here"}, headers)
                "DELETE":
                        session_id = _uuid()   # session reset
                        return _json_response(200, {}, headers)
                "OPTIONS":
                        return {
                                "status": 200,
                                "headers": {"Allow": "POST, GET, DELETE, OPTIONS"},
                                "body": "",
                        }
        return _json_response(405, {"error": "method not allowed"}, headers)


func _handle_jsonrpc(body: String, headers: Dictionary) -> Dictionary:
        var parsed = JSON.parse_string(body)
        if parsed == null or not (parsed is Dictionary) or not parsed.has("method"):
                return _json_response(400, {"jsonrpc": "2.0", "id": null,
                        "error": {"code": -32700, "message": "Parse error"}}, headers)
        var msg: Dictionary = parsed
        var id: Variant = msg.get("id", null)
        var is_notification: bool = id == null and not str(id) == "0"
        var method := str(msg.get("method", ""))
        var params: Variant = msg.get("params", {})

        # notifications must not get a JSON-RPC response body
        if method.begins_with("notifications/"):
                _dispatch_notification(method, params)
                return {"status": 202, "headers": {"Mcp-Session-Id": session_id}, "body": ""}

        var result: Variant = _dispatch(method, params, id)
        var out: Dictionary
        if result.has("error"):
                out = {"jsonrpc": "2.0", "id": id, "error": result["error"]}
        else:
                out = {"jsonrpc": "2.0", "id": id, "result": result["result"]}
        return _json_response(200, out, headers)


func _dispatch_notification(method: String, _params: Variant) -> void:
        pass  # initialized / cancelled / progress: nothing to track


# ---------------------------------------------------------------- jsonrpc dispatch

func _dispatch(method: String, params: Variant, id: Variant) -> Dictionary:
        var p: Dictionary = params if params is Dictionary else {}
        match method:
                "initialize":
                        return {"result": {
                                        "protocolVersion": PROTOCOL_VERSION,
                                        "capabilities": {
                                                        "tools": {"listChanged": false},
                                                        "resources": {"subscribe": false, "listChanged": false},
                                                        "prompts": {"listChanged": false},
                                        },
                                        "serverInfo": {
                                                        "name": "rpgmv2godot",
                                                        "version": _api().VERSION,
                                                        "about": "RPG Maker MV/MZ -> Godot bridge",
                                        },
                        }}
                "ping":
                        return {"result": {}}
                "tools/list":
                        return {"result": {"tools": _tools_list()}}
                "tools/call":
                        var tool_result: Dictionary = _call_tool(p, id)
                        return tool_result
                "resources/list":
                        return {"result": {"resources": _resources_list()}}
                "resources/read":
                        return _read_resource(p)
                "prompts/list":
                        return {"result": {"prompts": _prompts_list()}}
                "prompts/get":
                        return _get_prompt(p)
        return {"error": {"code": -32601, "message": "Method not found: %s" % method}}


# ---------------------------------------------------------------- tools

func _api() -> Node:
        return _ensure_api()


func _tools_list() -> Array:
        var defs := [
                _tool("server_info", "Server version, uptime and open project.", {}),
                _tool("open_project", "Open an RPG Maker MV/MZ project folder (contains data/ + img/). All other tools need this first.", {
                        "dir": _str("absolute or res:// path of the game folder"),
                }),
                _tool("project_info", "Project summary: map count, tilesets, MV/MZ, game title.", {}),
                _tool("list_maps", "List maps (id, name, size, tileset).", {
                        "limit": _int("max maps to list (default 100)"),
                }),
                _tool("map_tree", "The full RPG Maker map tree (parent/children) as text with transition links.", {}),
                _tool("transfers", "Transfer Player events (map transitions).", {
                        "map_id": _int("only this source map (omit for all)"),
                }),
                _tool("render_map", "Render one map exactly as RPG Maker draws it, to a PNG. Optionally return the PNG as a base64 image block for vision agents.", {
                        "map_id": _int("map to render"),
                        "out_path": _str("png path (default res://mcp_out/MapNNN.png)"),
                        "frame": _int("water animation frame 0-2"),
                        "return_image": _bool("include base64 image block (default false)"),
                }),
                _tool("build_tileset", "Build the Godot TileSet resource (atlas PNG + terrains + better-terrain + collisions + navigation).", {
                        "tileset_id": _int("RPG Maker tileset id"),
                }),
                _tool("build_map_scene", "Build the TileMapLayer scene (.tscn) of a map (y-sort, z-index, events, PNG).", {
                        "map_id": _int("map id"),
                }),
                _tool("build_character", "Build character resources (SpriteFrames) for a character sheet name.", {
                        "name": _str("img/characters/<name>.png without extension"),
                }),
                _tool("tile_catalog", "Semantic tile catalog of a tileset: every tile's text description, terrain refs, materials, connections.", {
                        "tileset_id": _int("tileset id"),
                        "sheet": _str("filter: A1/A2/A3/A4/B/C/D/E"),
                        "limit": _int("max entries (default 200)"),
                }),
                _tool("describe_tile", "Describe one tile in words (structure + material + passage).", {
                        "tileset_id": _int("tileset id"),
                        "tile": _any("mv tile id (int) or terrain ref like A2_07 or free text"),
                }),
                _tool("search_tiles", "Search tiles by description/material text. Returns tile refs + descriptions.", {
                        "tileset_id": _int("tileset id"),
                        "query": _str("free text, e.g. 'waterfall' or 'stone floor walkable'"),
                        "limit": _int("max hits (default 40)"),
                }),
                _tool("analyze_map", "Analyze an existing map into an AI-readable report: per-layer terrain usage with descriptions, ASCII material maps, events and transitions.", {
                        "map_id": _int("map to analyze"),
                        "ascii": _bool("include per-layer ASCII material maps (default true)"),
                }),
                _tool("generate_map", "Generate a NEW map from a text recipe (semantic terrain refs with RM-editor autoshaping), then render + scene build it.", {
                        "recipe": _any("recipe object: {name,width,height,tileset,map_id?,ops:[{layer,fill|terrain|tile|erase,rects?,points?}],events?[{name,x,y,character?,index?,transfer?[]}]}"),
                }),
                _tool("audit_assets", "Audit used/unused/duplicated assets of the game.", {
                        "hash_duplicates": _bool("MD5 duplicate groups (default false: faster)"),
                }),
                _tool("build_bundle", "Build the purged Godot-optimized release bundle (audits + copies used assets + generates resources).", {
                        "out_dir": _str("bundle output folder (default res://mcp_bundle)"),
                        "maps": _any("'all' | 'none' | array of map ids (default none)"),
                }),
                _tool("verify_better_terrain", "Verify a generated TileSet against the vendored better-terrain plugin.", {
                        "tileset_path": _str("path of the built .res/.tres"),
                }),
                _tool("get_docs", "Embedded documentation: index or one topic (rendering, tilesets, maps, semantics, mcp, cli, assets, tree, characters, architecture).", {
                        "name": _str("doc id (omit for the index)"),
                }),
        ]
        return defs


func _tool(name: String, description: String, props: Dictionary) -> Dictionary:
        return {
                "name": name,
                "description": description,
                "inputSchema": {
                        "type": "object",
                        "properties": props,
                },
        }


func _str(desc: String) -> Dictionary:
        return {"type": "string", "description": desc}


func _int(desc: String) -> Dictionary:
        return {"type": "integer", "description": desc}


func _bool(desc: String) -> Dictionary:
        return {"type": "boolean", "description": desc}


func _any(desc: String) -> Dictionary:
        return {"type": ["object", "array", "string", "integer"], "description": desc}


# ---------------------------------------------------------------- tool dispatch

func _call_tool(p: Dictionary, _id: Variant) -> Dictionary:
        var name := str(p.get("name", ""))
        var args: Dictionary = p.get("arguments", {})
        var a: Node = _api()
        var text := ""
        var images: Array = []
        var is_error := false

        # ---- project state ---------------------------------------------------
        if name != "server_info" and name != "open_project" and name != "get_docs" \
                        and not a.is_project_open():
                text = "No project open. Call open_project first (server_info works without one)."
                is_error = true
        else:
                match name:
                        "server_info":
                                text = "rpgmv2godot %s | protocol %s | port %d | requests %d | uptime %.0fs | project %s" % [
                                                a.VERSION, PROTOCOL_VERSION, port,
                                                http_requests_served(),
                                                (Time.get_ticks_msec() - started_at) / 1000.0,
                                                a.project.project_dir if a.is_project_open() else "-"]
                        "open_project":
                                var err: String = a.open_project(str(args.get("dir", "")))
                                is_error = err != ""
                                text = err if err != "" else "opened: %s (%d maps, %s)" % [
                                                a.project.project_dir, a.project.map_ids().size(),
                                                "MZ" if a.project.is_mz else "MV"]
                        "project_info":
                                text = _project_info_text(a)
                        "list_maps":
                                text = _list_maps_text(a, int(args.get("limit", 100)))
                        "map_tree":
                                var tree: RPGMVMapTree = a.build_map_tree()
                                text = tree.to_text()
                        "transfers":
                                var map_id := int(args.get("map_id", -1))
                                var tr: Array = a.find_transfers(map_id)
                                text = "%d transfers\n" % tr.size() + JSON.stringify(tr.slice(0, 50), "\t")
                        "render_map":
                                var mid := int(args.get("map_id", 0))
                                var out_path: String = args.get("out_path", OUT_DIR + "/Map%03d.png" % mid)
                                var opts := {}
                                if args.has("frame"):
                                        opts["frame"] = int(args["frame"])
                                var png: String = a.render_map_png(mid, out_path, opts)
                                is_error = png == ""
                                text = png if png != "" else "render failed for map %d" % mid
                                if png != "" and bool(args.get("return_image", false)):
                                        images.append(_image_block(png))
                        "build_tileset":
                                var tid := int(args.get("tileset_id", 0))
                                var tpath: String = a.build_tileset(tid, OUT_DIR + "/tilesets")
                                is_error = tpath == ""
                                text = tpath if tpath != "" else "tileset %d failed" % tid
                        "build_map_scene":
                                var sid := int(args.get("map_id", 0))
                                var spath: String = a.build_map_scene(sid, OUT_DIR + "/scenes")
                                is_error = spath == ""
                                text = spath if spath != "" else "scene %d failed" % sid
                        "build_character":
                                var cname: String = args.get("name", "")
                                var cpath: String = a.build_character(cname, OUT_DIR + "/characters")
                                is_error = cpath == ""
                                text = cpath if cpath != "" else "character '%s' failed" % cname
                        "tile_catalog":
                                text = _tile_catalog_text(a, args)
                        "describe_tile":
                                text = _describe_text(a, args)
                        "search_tiles":
                                text = _search_text(a, args)
                        "analyze_map":
                                var amid := int(args.get("map_id", 0))
                                var report: Dictionary = a.analyze_map(amid)
                                is_error = report.is_empty()
                                if not is_error:
                                        text = a.analyze_map_text(amid)
                                        if bool(args.get("ascii", true)):
                                                var an := RPGMVMapAnalyzer.new()
                                                an.project = a.project
                                                an.analyze_map(amid)
                                                text += "\n\n" + an.ascii_layers()
                        "generate_map":
                                var recipe: Variant = args.get("recipe", {})
                                var gen: Dictionary = a.generate_map(recipe if recipe is Dictionary else {})
                                is_error = gen.is_empty()
                                if not is_error:
                                        var new_id := int(gen["mapId"])
                                        var png2: String = a.render_map_png(new_id,
                                                        OUT_DIR + "/Map%03d_AI.png" % new_id)
                                        text = "generated Map%03d '%s' (%dx%d)\nrender: %s\nanalyze it with analyze_map(%d)" % [
                                                        new_id, gen["name"], gen["width"], gen["height"], png2, new_id]
                        "audit_assets":
                                var rep: Dictionary = a.audit_assets({"hash_duplicates": bool(args.get("hash_duplicates", false))})
                                var aud := RPGMVAssetAuditor.new()
                                aud.project = a.project
                                aud.report = rep
                                text = aud.to_text()
                        "build_bundle":
                                var outd: String = args.get("out_dir", "res://mcp_bundle")
                                var maps_arg: Variant = args.get("maps", "none")
                                var bopts := {}
                                if maps_arg is Array or str(maps_arg) in ["all", "none"]:
                                        bopts["maps"] = maps_arg
                                var bpath: String = a.build_bundle(outd, bopts)
                                is_error = bpath == ""
                                text = bpath if bpath != "" else "bundle failed"
                        "verify_better_terrain":
                                var vres: Dictionary = a.verify_better_terrain(str(args.get("tileset_path", "")))
                                is_error = not bool(vres.get("ok", false))
                                text = JSON.stringify(vres, "\t")
                        "get_docs":
                                text = _docs_text(str(args.get("name", "")))
                        _:
                                return {"error": {"code": -32601, "message": "Unknown tool: %s" % name}}

        var content: Array = [{"type": "text", "text": text}]
        content.append_array(images)
        return {"result": {"content": content, "isError": is_error}}


# ---------------------------------------------------------------- tool helpers

func _project_info_text(a: Node) -> String:
        var p: RPGMVProject = a.project
        var title: String = str(p.system.get("gameTitle", ""))
        return "game: %s | engine: %s | maps: %d | tilesets: %d | dir: %s" % [
                        title, "MZ" if p.is_mz else "MV", p.map_ids().size(),
                        p.tilesets.size(), p.project_dir]


func _list_maps_text(a: Node, limit: int) -> String:
        var ids: PackedInt32Array = a.project.map_ids()
        var out := "%d maps (showing %d):\n" % [ids.size(), mini(limit, ids.size())]
        var shown := 0
        for id in ids:
                if shown >= limit:
                        break
                var m: Dictionary = a.project.get_map(id)
                if m.is_empty():
                        out += "Map%03d %s (unloaded)\n" % [id, a.project.map_name(id)]
                        shown += 1
                        continue
                out += "Map%03d %-28s %dx%d ts=%d events=%d\n" % [
                                id, a.project.map_name(id), int(m.get("width", 0)),
                                int(m.get("height", 0)), int(m.get("tilesetId", 0)),
                                m.get("events", []).size()]
                shown += 1
        return out


func _tile_catalog_text(a: Node, args: Dictionary) -> String:
        var tid := int(args.get("tileset_id", 0))
        var sheet: String = args.get("sheet", "")
        var limit := int(args.get("limit", 200))
        var cat: Dictionary = a.tile_catalog(tid)
        if cat.is_empty():
                return "tileset %d has no catalog" % tid
        var header := "tileset %d '%s': %d kinds / %d tiles\n" % [
                        tid, cat["tileset_name"], cat["kinds"].size(), cat["tiles"].size()]
        var lines: Array = []
        for t in cat["tiles"]:
                if sheet != "" and not str(t["sheet"]).contains(sheet):
                        continue
                lines.append("mv:%d %-7s %s" % [t["mv_tile_id"], t["ref"], t["description"]])
                if lines.size() >= limit:
                        break
        return header + "\n".join(lines)


func _describe_text(a: Node, args: Dictionary) -> String:
        var tid := int(args.get("tileset_id", 0))
        var tile: Variant = args.get("tile", "")
        if tile is float or tile is int:
                return a.describe_tile(tid, int(tile))
        var ref := str(tile)
        if ref.is_valid_int():
                return a.describe_tile(tid, int(ref))
        var sem := RPGMVTileSemantics.new()
        sem.project = a.project
        var mv := sem.resolve_ref(tid, ref)
        if mv < 0:
                return "no tile found for '%s'" % ref
        return a.describe_tile(tid, mv)


func _search_text(a: Node, args: Dictionary) -> String:
        var tid := int(args.get("tileset_id", 0))
        var query: String = args.get("query", "")
        var limit := int(args.get("limit", 40))
        var hits: Array = a.search_tiles(tid, query, limit)
        var out := "%d hits for '%s':\n" % [hits.size(), query]
        for h in hits:
                out += "mv:%d %-7s %s\n" % [h["mv_tile_id"], h["ref"], h["description"]]
        return out


func _image_block(png_path: String) -> Dictionary:
        var bytes := FileAccess.get_file_as_bytes(png_path)
        return {
                "type": "image",
                "data": Marshalls.raw_to_base64(bytes),
                "mimeType": "image/png",
        }


# ---------------------------------------------------------------- resources

func _resources_list() -> Array:
        var out: Array = []
        for doc in _doc_paths():
                out.append({
                        "uri": "rpgmv2godot://docs/" + doc.get_file().get_basename(),
                        "name": doc.get_file(),
                        "mimeType": "text/markdown",
                        "description": "Embedded doc: " + doc.get_file(),
                })
        return out


func _read_resource(p: Dictionary) -> Dictionary:
        var uri := str(p.get("uri", ""))
        if not uri.begins_with("rpgmv2godot://docs/"):
                return {"error": {"code": -32602, "message": "unknown resource uri: %s" % uri}}
        var name := uri.substr(len("rpgmv2godot://docs/"))
        var path := _doc_file(name)
        if path == "" or not FileAccess.file_exists(path):
                return {"error": {"code": -32602, "message": "resource not found: %s" % uri}}
        var text := FileAccess.get_file_as_string(path)
        return {"result": {"contents": [{
                        "uri": uri,
                        "mimeType": "text/markdown",
                        "text": text,
        }]}}


# ---------------------------------------------------------------- prompts

func _prompts_list() -> Array:
        return [
                {"name": "analyze-map", "description": "Guidance for analyzing an RPG Maker map through rpgmv2godot tools.",
                 "arguments": [{"name": "map_id", "description": "map to analyze", "required": true}]},
                {"name": "draw-map", "description": "Guidance for drawing a new map with the generate_map recipe format.",
                 "arguments": []},
        ]


func _get_prompt(p: Dictionary) -> Dictionary:
        var name := str(p.get("name", ""))
        var args: Dictionary = p.get("arguments", {})
        var msgs: Array = []
        if name == "analyze-map":
                var mid := str(args.get("map_id", "?"))
                msgs = [
                        {"role": "user", "content": {"type": "text", "text":
                                        "Analyze the RPG Maker map %s: call get_docs('rendering'), then analyze_map(%s), describe what the terrain layers compose (floors, walls, water, decoration) and list the transitions to other maps." % [mid, mid]}},
                ]
        elif name == "draw-map":
                msgs = [
                        {"role": "user", "content": {"type": "text", "text":
                                        "Call get_docs('semantics') and tile_catalog for the tileset you want, pick terrains by description, then compose a generate_map recipe: fill the floor, paint walls/roofs as terrain rects, add object tiles as points, and add transfer events. generate_map returns a rendered PNG path you can inspect."}},
                ]
        else:
                return {"error": {"code": -32602, "message": "unknown prompt: %s" % name}}
        return {"result": {"description": name, "messages": msgs}}


# ---------------------------------------------------------------- docs

func _docs_text(name: String) -> String:
        if name == "":
                var idx := "Available docs (get_docs(name) or resources/read rpgmv2godot://docs/<name>):\n"
                for d in _doc_paths():
                        idx += "- " + d.get_file().get_basename() + "\n"
                idx += "\nREADME.md"
                return idx
        var path := _doc_file(name)
        if path == "":
                return "unknown doc: %s" % name
        return FileAccess.get_file_as_string(path)


func _doc_paths() -> Array:
        var out: Array = []
        var dir := "res://addons/rpgmv2godot/docs"
        var da := DirAccess.open(dir)
        if da != null:
                da.list_dir_begin()
                var f := da.get_next()
                while f != "":
                        if f.ends_with(".md"):
                                out.append(dir + "/" + f)
                        f = da.get_next()
                da.list_dir_end()
                out.sort()
        if out.is_empty() and FileAccess.file_exists("res://README.md"):
                out.append("res://README.md")   # fallback until docs/ exists
        return out


func _doc_file(name: String) -> String:
        for d in _doc_paths():
                if d.get_file().get_basename() == name:
                        return d
        return ""


# ---------------------------------------------------------------- helpers

func _json_response(status: int, payload: Variant, headers: Dictionary) -> Dictionary:
        var out_headers := {"Mcp-Session-Id": session_id}
        for k in headers:
                if k.to_lower() in ["origin", "access-control-request-method"]:
                        out_headers["Access-Control-Allow-Origin"] = "*"
        return {
                "status": status,
                "headers": out_headers,
                "body": JSON.stringify(payload) if payload is Dictionary else str(payload),
        }


func _uuid() -> String:
        var rng := RandomNumberGenerator.new()
        rng.randomize()
        var hex := "0123456789abcdef"
        var out := ""
        for i in 32:
                out += hex[rng.randi() % 16]
        return "%s-%s-%s-%s-%s" % [out.substr(0, 8), out.substr(8, 4),
                        out.substr(12, 4), out.substr(16, 4), out.substr(20, 12)]
