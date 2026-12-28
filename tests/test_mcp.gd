extends SceneTree
## Task 4 test: MCP HTTP server (pure GDScript).
## Starts the server on a port, then drives it as a real MCP client with
## HTTPClient: initialize (session id), notifications, tools/list, tools/call
## (project_info, search, analyze, generate_map with image return,
## resources/read, prompts/get, ping, error cases, GET -> 405).
const TestUtil = preload("res://tests/util.gd")

const PORT := 9891
const BASE := "127.0.0.1"

var failures := 0
var server: Node


func _init():
        call_deferred("_run")


func _run() -> void:
        server = load("res://addons/rpgmv2godot/mcp/mcp_server.gd").new()
        root.add_child(server)
        if not server.start(PORT):
                failures += 1
                _check(false, "server did not start")
                _finish()
                return
        await process_frame

        # ---- initialize ------------------------------------------------------
        var init := await _rpc({"jsonrpc": "2.0", "id": 1, "method": "initialize",
                        "params": {"protocolVersion": "2025-06-18",
                                        "capabilities": {}, "clientInfo": {"name": "test", "version": "0"}}})
        _check(init.has("result") and init["result"].get("protocolVersion") == "2025-06-18",
                        "initialize result")
        _check(str(init["result"].get("serverInfo", {}).get("name", "")) == "rpgmv2godot",
                        "serverInfo name")
        _check(_last_headers.has("Mcp-Session-Id") and str(_last_headers["Mcp-Session-Id"]) != "",
                        "session id header")

        # ---- notification: 202 empty ------------------------------------------
        var notif := await _post_raw(JSON.stringify({"jsonrpc": "2.0", "method": "notifications/initialized"}))
        _check(notif.status == 202 and notif.body == "", "notification -> 202 empty")

        # ---- ping ---------------------------------------------------------------
        var ping := await _rpc({"jsonrpc": "2.0", "id": 2, "method": "ping"})
        _check(ping.has("result"), "ping")

        # ---- tools/list ----------------------------------------------------------
        var tools := await _rpc({"jsonrpc": "2.0", "id": 3, "method": "tools/list"})
        var tool_names: Array = []
        if tools.has("result"):
                for t in tools["result"]["tools"]:
                        tool_names.append(t["name"])
        _check(tool_names.size() >= 18, "tool count %d" % tool_names.size())
        for must in ["render_map", "generate_map", "analyze_map", "search_tiles",
                        "open_project", "build_bundle", "get_docs"]:
                _check(must in tool_names, "tool present: " + must)

        # ---- open the game ---------------------------------------------------------
        var open := await _call_tool("open_project", {"dir": TestUtil.game_dir()})
        _check(open.contains("opened") and open.contains("336 maps"), "open_project: " + open.substr(0, 60))

        var info := await _call_tool("project_info", {})
        _check(info.contains("maps: 336"), "project_info: " + info.substr(0, 60))

        # ---- search + describe ------------------------------------------------------
        var search := await _call_tool("search_tiles", {"tileset_id": 2, "query": "waterfall", "limit": 5})
        _check(search.contains("hits for 'waterfall'") and search.contains("mv:"), "search_tiles")

        # ---- analyze a real map -------------------------------------------------------
        var analyze := await _call_tool("analyze_map", {"map_id": 1, "ascii": true})
        _check(analyze.contains("MAP 001") and analyze.contains("LAYER 0") and analyze.contains("A2_00"),
                        "analyze_map content")
        _check(analyze.contains("w") or analyze.contains("g"), "ascii layer present")

        # ---- generate_map via MCP -------------------------------------------------------
        var gen := await _call_tool("generate_map", {"recipe": {
                        "name": "MCP Square", "width": 10, "height": 8, "tileset": 2, "map_id": 902,
                        "ops": [
                                        {"layer": 0, "fill": "A2_00"},
                                        {"layer": 0, "terrain": "A2_02", "rects": [[2, 2, 4, 3]]},
                        ],
                        "events": [{"name": "out", "x": 1, "y": 1, "transfer": [1, 8, 6]}],
        }})
        _check(gen.contains("generated Map902") and gen.contains("res://"), "generate_map: " + gen.substr(0, 80))

        # ---- render with base64 image block -----------------------------------------------
        var render := await _rpc({"jsonrpc": "2.0", "id": 9, "method": "tools/call", "params": {
                        "name": "render_map", "arguments": {"map_id": 902, "return_image": true}}})
        var content: Array = render["result"]["content"]
        var has_text: bool = content.any(func(c): return c["type"] == "text")
        var has_image: bool = content.any(func(c): return c["type"] == "image" and c["data"].length() > 1000)
        _check(has_text and has_image, "render_map returns text + image block")

        # ---- resources ---------------------------------------------------------------
        var res := await _rpc({"jsonrpc": "2.0", "id": 10, "method": "resources/list"})
        _check(res.has("result") and res["result"]["resources"].size() >= 1, "resources/list")
        if res.has("result") and res["result"]["resources"].size() > 0:
                var uri: String = res["result"]["resources"][0]["uri"]
                var read := await _rpc({"jsonrpc": "2.0", "id": 11, "method": "resources/read",
                                "params": {"uri": uri}})
                _check(read.has("result") and read["result"]["contents"][0]["text"].length() > 50,
                                "resources/read " + uri)

        # ---- prompts ---------------------------------------------------------------
        var prompts := await _rpc({"jsonrpc": "2.0", "id": 12, "method": "prompts/list"})
        _check(prompts.has("result") and prompts["result"]["prompts"].size() >= 2, "prompts/list")
        var gp := await _rpc({"jsonrpc": "2.0", "id": 13, "method": "prompts/get",
                        "params": {"name": "draw-map"}})
        _check(gp.has("result") and gp["result"]["messages"].size() >= 1, "prompts/get draw-map")

        # ---- error cases ------------------------------------------------------------
        var bad_method := await _rpc({"jsonrpc": "2.0", "id": 14, "method": "no/such"})
        _check(bad_method.has("error") and int(bad_method["error"]["code"]) == -32601, "method not found")
        var bad_tool := await _rpc({"jsonrpc": "2.0", "id": 15, "method": "tools/call",
                        "params": {"name": "nonexistent"}})
        _check(bad_tool.has("error"), "unknown tool error")
        var get405 := await _http_get("/mcp")
        _check(get405.status == 405, "GET /mcp -> 405")

        # ---- served count + shutdown ------------------------------------------------
        await process_frame
        _check(server.http_requests_served() >= 10, "requests counted: %d" % server.http_requests_served())
        server.stop()
        print("TEST-MCP ", "OK" if failures == 0 else "FAILED (%d)" % failures)
        _finish()


func _finish() -> void:
        if failures > 0:
                quit(1)
        else:
                quit(0)


func _check(ok: bool, what: String) -> void:
        if ok:
                print("  ok  ", what)
        else:
                failures += 1
                print("  FAIL ", what)


# ---------------------------------------------------------------- http client

var _last_headers := {}


func _rpc(msg: Dictionary) -> Dictionary:
        var resp := await _post_raw(JSON.stringify(msg))
        _last_headers = resp.headers
        var parsed = JSON.parse_string(resp.body)
        return parsed if parsed is Dictionary else {}


func _call_tool(name: String, arguments: Dictionary) -> String:
        var r := await _rpc({"jsonrpc": "2.0", "id": 0, "method": "tools/call",
                        "params": {"name": name, "arguments": arguments}})
        if r.is_empty() or not r.has("result"):
                return "ERROR: " + JSON.stringify(r)
        for c in r["result"].get("content", []):
                if c.get("type", "") == "text":
                        return str(c.get("text", ""))
        return ""


func _post_raw(body: String) -> Dictionary:
        return await _request(HTTPClient.METHOD_POST, "/mcp", body)


func _http_get(path: String) -> Dictionary:
        return await _request(HTTPClient.METHOD_GET, path, "")


func _request(method: int, path: String, body: String) -> Dictionary:
        var client := HTTPClient.new()
        var err := client.connect_to_host(BASE, PORT)
        if err != OK:
                return {"status": -1, "body": "", "headers": {}}
        await process_frame
        while client.get_status() in [HTTPClient.STATUS_CONNECTING, HTTPClient.STATUS_RESOLVING]:
                client.poll()
                await process_frame
        var headers := ["Content-Type: application/json",
                        "Accept: application/json, text/event-stream"]
        if body != "":
                headers.append("Content-Length: " + str(body.to_utf8_buffer().size()))
        err = client.request_raw(method, path, headers, body.to_utf8_buffer())
        var polls := 0
        while not client.has_response() and polls < 300:
                client.poll()
                if client.get_status() == HTTPClient.STATUS_DISCONNECTED:
                        break
                await process_frame
                polls += 1
        if not client.has_response():
                return {"status": -3, "body": "", "headers": {}}
        var code: int = client.get_response_code()
        var resp_headers := client.get_response_headers_as_dictionary()
        var chunks: PackedByteArray = []
        while client.get_status() == HTTPClient.STATUS_BODY:
                client.poll()
                var chunk: PackedByteArray = client.read_response_body_chunk()
                if chunk.size() > 0:
                        chunks.append_array(chunk)
                await process_frame
        return {"status": code, "body": chunks.get_string_from_utf8(), "headers": resp_headers}
