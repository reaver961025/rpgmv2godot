@tool
extends Control
## Editor dock (RPGMVImport) — GUI frontend over the RPGMV2G autoload.
## Three tabs:
##   - Importar: abrir proyecto, render, tilesets, escenas, personajes,
##     árbol, auditoría, bundle, semántica
##   - Docs: la documentación embebida (markdown → BBCode)
##   - MCP: servidor MCP HTTP en el puerto que se elija
## La misma API que usan la CLI y el servidor MCP.

var _path_edit: LineEdit
var _map_edit: SpinBox
var _status: Label
var _preview: TextureRect
var _tree_text: RichTextLabel

var _docs_list: ItemList
var _docs_text: RichTextLabel
var _docs_search: LineEdit

var _mcp_port: SpinBox
var _mcp_btn: Button
var _mcp_status: Label
var _server: Node


func _ready() -> void:
        name = "RPGMVImport"
        custom_minimum_size = Vector2(320, 400)
        var tabs := TabContainer.new()
        add_child(tabs)

        tabs.add_child(_build_import_tab())
        tabs.add_child(_build_docs_tab())
        tabs.add_child(_build_mcp_tab())


# ---------------------------------------------------------------- import tab

func _build_import_tab() -> Control:
        var vb := VBoxContainer.new()
        vb.name = "Importar"
        _path_edit = LineEdit.new()
        _path_edit.placeholder_text = "Ruta al proyecto MV/MZ (data/ + img/)"
        vb.add_child(_path_edit)
        vb.add_child(_btn("Open project", _open))
        _map_edit = SpinBox.new()
        _map_edit.min_value = 1
        _map_edit.max_value = 9999
        vb.add_child(_map_edit)
        vb.add_child(_btn("Render map -> PNG + preview", _render))
        vb.add_child(_btn("Build tileset (terrains+BT+collision+nav)", _tileset))
        vb.add_child(_btn("Build map scene (.tscn + .png)", _scene))
        vb.add_child(_btn("Build characters (Actor1)", _chars))
        vb.add_child(_btn("Map tree / transitions", _tree))
        vb.add_child(_btn("Audit assets (used/unused/dups)", _audit))
        vb.add_child(_btn("Tile vocabulary (AI) + catalog", _vocab))
        vb.add_child(_btn("Analyze map (AI report)", _analyze))
        _status = Label.new()
        _status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
        vb.add_child(_status)
        _preview = TextureRect.new()
        _preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
        _preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
        _preview.custom_minimum_size = Vector2(0, 220)
        vb.add_child(_preview)
        _tree_text = RichTextLabel.new()
        _tree_text.scroll_active = true
        _tree_text.custom_minimum_size = Vector2(0, 160)
        vb.add_child(_tree_text)
        return vb


# ---------------------------------------------------------------- docs tab

func _build_docs_tab() -> Control:
        var vb := VBoxContainer.new()
        vb.name = "Docs"
        var help := Label.new()
        help.text = "Documentación embebida: cómo dibuja RPG Maker los mapas, cómo lo hacemos en Godot, semántica IA, MCP, CLI..."
        help.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
        vb.add_child(help)
        _docs_search = LineEdit.new()
        _docs_search.placeholder_text = "Buscar en la documentación..."
        _docs_search.text_changed.connect(_docs_filter)
        vb.add_child(_docs_search)
        var hb := HBoxContainer.new()
        _docs_list = ItemList.new()
        _docs_list.custom_minimum_size = Vector2(120, 0)
        _docs_list.item_selected.connect(func(i): _show_doc(RPGMVDocs.list_docs()[i]))
        hb.add_child(_docs_list)
        _docs_text = RichTextLabel.new()
        _docs_text.scroll_active = true
        _docs_text.bbcode_enabled = true
        hb.add_child(_docs_text)
        hb.size_flags_vertical = Control.SIZE_EXPAND_FILL
        vb.add_child(hb)
        vb.size_flags_vertical = Control.SIZE_EXPAND_FILL
        _docs_filter("")
        return vb


func _docs_filter(query: String) -> void:
        _docs_list.clear()
        var ids := RPGMVDocs.list_docs()
        if query.strip_edges() == "":
                for id in ids:
                        _docs_list.add_item("%s\n%s" % [id, RPGMVDocs.doc_title(id)])
                if ids.size() > 0:
                        _show_doc(ids[0])
                return
        for hit in RPGMVDocs.search_docs(query, 40):
                _docs_list.add_item("%s:%d" % [hit.id, hit.line_no])
        for i in _docs_list.item_count:
                _docs_list.set_item_metadata(i, i)


func _show_doc(doc_id: String) -> void:
        var text := RPGMVDocs.get_doc(doc_id)
        if text == "":
                _docs_text.text = "Sin contenido para " + doc_id
                return
        _docs_text.text = RPGMVDocs.to_bbcode(text)


# ---------------------------------------------------------------- mcp tab

func _build_mcp_tab() -> Control:
        var vb := VBoxContainer.new()
        vb.name = "MCP"
        var info := Label.new()
        info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
        info.text = "Servidor MCP (JSON-RPC sobre HTTP, GDScript puro) para que un agente de IA maneje el addon: 19 tools (render, tilesets, escenas, semántica, recetas, análisis, auditoría, bundle, docs)."
        vb.add_child(info)
        var hb := HBoxContainer.new()
        var lbl := Label.new()
        lbl.text = "Puerto:"
        hb.add_child(lbl)
        _mcp_port = SpinBox.new()
        _mcp_port.min_value = 1024
        _mcp_port.max_value = 65535
        _mcp_port.value = 9877
        hb.add_child(_mcp_port)
        vb.add_child(hb)
        _mcp_btn = _btn("Start MCP server", _mcp_toggle)
        vb.add_child(_mcp_btn)
        _mcp_status = Label.new()
        _mcp_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
        _mcp_status.text = "POST http://127.0.0.1:<puerto>/mcp — ver docs tab: mcp"
        vb.add_child(_mcp_status)
        return vb


func _mcp_toggle() -> void:
        if _server != null:
                _server.stop()
                _server.queue_free()
                _server = null
                _mcp_btn.text = "Start MCP server"
                _mcp_status.text = "detenido"
                return
        _server = load("res://addons/rpgmv2godot/mcp/mcp_server.gd").new()
        add_child(_server)
        var port := int(_mcp_port.value)
        if not _server.start(port):
                _server.queue_free()
                _server = null
                _mcp_status.text = "ERROR: puerto %d ocupado" % port
                return
        _mcp_btn.text = "Stop MCP server"
        _mcp_status.text = "escuchando en http://127.0.0.1:%d/mcp" % port


# ---------------------------------------------------------------- import actions

func _btn(label: String, cb: Callable) -> Button:
        var b := Button.new()
        b.text = label
        b.pressed.connect(cb)
        return b


func _api():
        return get_node_or_null("/root/RPGMV2G")


func _need_project() -> bool:
        var api = _api()
        if api == null:
                _status.text = "autoload RPGMV2G missing (enable the plugin)"
                return false
        if not api.is_project_open():
                _status.text = "Open the project first (ruta + Open project)"
                return false
        return true


func _open() -> void:
        var api = _api()
        if api == null:
                _status.text = "autoload RPGMV2G missing (enable the plugin)"
                return
        var err: String = api.open_project(_path_edit.text.strip_edges())
        _status.text = err if err != "" else "Project open: %d maps" % api.project.map_ids().size()


func _render() -> void:
        if not _need_project(): return
        var api = _api()
        var id := int(_map_edit.value)
        var out := "res://rpgmv_out/Map%03d.png" % id
        var p: String = api.render_map_png(id, out, {})
        _status.text = "Rendered: " + p
        if p != "":
                var img := Image.new()
                img.load(p)
                _preview.texture = ImageTexture.create_from_image(img)


func _tileset() -> void:
        if not _need_project(): return
        var api = _api()
        var m: Dictionary = api.project.get_map(int(_map_edit.value))
        if m.is_empty():
                _status.text = "Map not loaded"
                return
        var p: String = api.build_tileset(int(m["tilesetId"]), "res://rpgmv_out/tilesets/")
        _status.text = "TileSet: " + p


func _scene() -> void:
        if not _need_project(): return
        var api = _api()
        var p: String = api.build_map_scene(int(_map_edit.value), "res://rpgmv_out/scenes/")
        _status.text = "Scene: " + p


func _chars() -> void:
        if not _need_project(): return
        var api = _api()
        var p: String = api.build_character("Actor1", "res://rpgmv_out/characters/")
        _status.text = "Characters: " + p


func _tree() -> void:
        if not _need_project(): return
        var api = _api()
        var tree: RPGMVMapTree = api.build_map_tree()
        _tree_text.text = tree.to_text()
        _status.text = "Tree: %d nodes, %d transitions" % [tree.nodes.size(), tree.transfers.size()]


func _audit() -> void:
        if not _need_project(): return
        var api = _api()
        var rep: Dictionary = api.audit_assets({"hash_duplicates": false})
        var aud := RPGMVAssetAuditor.new()
        aud.project = api.project
        aud.report = rep
        _tree_text.text = aud.to_text()
        _status.text = "Audit: %d used / %d unused" % [rep.used_count, rep.unused_count]


func _vocab() -> void:
        if not _need_project(): return
        var api = _api()
        var m: Dictionary = api.project.get_map(int(_map_edit.value))
        var paths: Dictionary = api.export_tile_vocabulary(int(m["tilesetId"]), "res://rpgmv_out")
        _status.text = "Vocabulary: %s | catalog: %s" % [paths["vocabulary"], paths["catalog"]]
        _tree_text.text = FileAccess.get_file_as_string(paths["vocabulary"])


func _analyze() -> void:
        if not _need_project(): return
        var api = _api()
        _tree_text.text = api.analyze_map_text(int(_map_edit.value))
        _status.text = "Análisis IA del mapa %d listo" % int(_map_edit.value)
