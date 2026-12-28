extends SceneTree
## Standalone MCP server entry (pure GDScript, headless):
##   godot --headless --path <godot-project> \
##       -s addons/rpgmv2godot/mcp/mcp_server_main.gd -- --port 9877 --game <mv-project>
## Opens the game when --game is given, serves MCP on 0.0.0.0/127.0.0.1.

var _server: Node


func _init() -> void:
        var argv := OS.get_cmdline_user_args()
        var port := 9877
        var game := ""
        var bind := "127.0.0.1"
        var i := 0
        while i < argv.size():
                match argv[i]:
                        "--port", "-p":
                                if i + 1 < argv.size():
                                        port = int(argv[i + 1])
                        "--game", "-g":
                                if i + 1 < argv.size():
                                        game = argv[i + 1]
                        "--bind", "-b":
                                if i + 1 < argv.size():
                                        bind = argv[i + 1]
                i += 1

        var server_script := load("res://addons/rpgmv2godot/mcp/mcp_server.gd")
        _server = server_script.new()
        _server.bind_address = bind
        root.add_child(_server)

        if game != "":
                var api: Node = _server._ensure_api()
                var err: String = api.open_project(game)
                if err != "":
                        printerr("open_project failed: ", err)
                else:
                        print("opened: ", game, " (", api.project.map_ids().size(), " maps)")

        if not _server.start(port):
                printerr("cannot listen on ", bind, ":", port)
                quit(1)
                return
        print("rpgmv2godot MCP server listening on http://", bind, ":", port, "/mcp")
        print("waiting for JSON-RPC (Ctrl+C to stop)")
        # keep running: the SceneTree main loop keeps polling _process
