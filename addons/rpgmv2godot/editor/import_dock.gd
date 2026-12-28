@tool
extends Control
## Editor dock: pick an MV/MZ project folder, render maps to PNG, build
## tilesets/scenes/characters, browse the map tree. Thin wrapper over
## the RPGMV2G autoload API (the same API the CLI/MCP frontends use).

var _path_edit: LineEdit
var _open_btn: Button
var _map_edit: SpinBox
var _render_btn: Button
var _tileset_btn: Button
var _scene_btn: Button
var _chars_btn: Button
var _tree_btn: Button
var _tree_text: RichTextLabel
var _status: Label
var _preview: TextureRect


func _ready() -> void:
	name = "RPGMVImport"
	var vb := VBoxContainer.new()
	add_child(vb)
	_path_edit = LineEdit.new()
	_path_edit.placeholder_text = "Path to RPG Maker MV/MZ project (data/ + img/)"
	vb.add_child(_path_edit)
	_open_btn = Button.new()
	_open_btn.text = "Open project"
	_open_btn.pressed.connect(_open)
	vb.add_child(_open_btn)
	_map_edit = SpinBox.new()
	_map_edit.min_value = 1
	_map_edit.max_value = 9999
	vb.add_child(_map_edit)
	_render_btn = _mk("Render map -> PNG + preview", _render)
	_tileset_btn = _mk("Build tileset (terrain+collision+nav)", _tileset)
	_scene_btn = _mk("Build map scene (.tscn + .png)", _scene)
	_chars_btn = _mk("Build characters (Actor1)", _chars)
	_tree_btn = _mk("Map tree / transitions", _tree)
	vb.add_child(_render_btn)
	vb.add_child(_tileset_btn)
	vb.add_child(_scene_btn)
	vb.add_child(_scene_btn)
	vb.add_child(_chars_btn)
	vb.add_child(_tree_btn)
	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(_status)
	_preview = TextureRect.new()
	_preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_preview.custom_minimum_size = Vector2(0, 240)
	vb.add_child(_preview)
	_tree_text = RichTextLabel.new()
	_tree_text.scroll_active = true
	vb.add_child(_tree_text)


func _mk(label: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = label
	b.pressed.connect(cb)
	return b


func _api():
	return get_node_or_null("/root/RPGMV2G")


func _open() -> void:
	var api = _api()
	if api == null:
		_status.text = "autoload RPGMV2G missing (enable the plugin)"
		return
	var err: String = api.open_project(_path_edit.text.strip_edges())
	_status.text = err if err != "" else "Project open: %d maps" % api.project.map_ids().size()


func _render() -> void:
	var api = _api()
	if api == null: return
	var id := int(_map_edit.value)
	var out := "res://rpgmv_out/Map%03d.png" % id
	var p: String = api.render_map_png(id, out, {})
	_status.text = "Rendered: " + p
	if p != "":
		var img := Image.new()
		img.load(p)
		_preview.texture = ImageTexture.create_from_image(img)


func _tileset() -> void:
	var api = _api()
	if api == null: return
	var m: Dictionary = api.project.get_map(int(_map_edit.value))
	if m.is_empty():
		_status.text = "Map not loaded"
		return
	var p: String = api.build_tileset(int(m["tilesetId"]), "res://rpgmv_out/tilesets/")
	_status.text = "TileSet: " + p


func _scene() -> void:
	var api = _api()
	if api == null: return
	var p: String = api.build_map_scene(int(_map_edit.value), "res://rpgmv_out/scenes/")
	_status.text = "Scene: " + p


func _chars() -> void:
	var api = _api()
	if api == null: return
	var p: String = api.build_character("Actor1", "res://rpgmv_out/characters/")
	_status.text = "Characters: " + p


func _tree() -> void:
	var api = _api()
	if api == null: return
	var tree: RPGMVMapTree = api.build_map_tree()
	_tree_text.text = tree.to_text()
	_status.text = "Tree: %d nodes, %d transitions" % [tree.nodes.size(), tree.transfers.size()]
