@tool
extends EditorPlugin
## RPGMV2Godot editor plugin: adds the "RPG MV Import" dock and makes sure
## the vendored better-terrain addon (deps of our generated TileSets) has its
## `BetterTerrain` autoload registered in host projects.

const BT_AUTOLOAD := "BetterTerrain"
const BT_SCRIPT := "res://addons/better-terrain/BetterTerrain.gd"


func _enter_tree() -> void:
	_ensure_better_terrain_autoload()
	var dock := preload("editor/import_dock.gd").new()
	add_control_to_dock(DOCK_SLOT_LEFT_UL, dock)


func _exit_tree() -> void:
	pass


## Register the vendored better-terrain autoload when missing (the same
## registration its own editor plugin performs). Does not save the project
## settings: that happens when the host project saves.
func _ensure_better_terrain_autoload() -> void:
	if not ResourceLoader.exists(BT_SCRIPT):
		push_warning("rpgmv2godot: vendored better-terrain not found (%s)" % BT_SCRIPT)
		return
	var registered: Variant = ProjectSettings.get_setting("autoload/" + BT_AUTOLOAD, "")
	if registered == "" or str(registered).is_empty():
		ProjectSettings.set_setting("autoload/" + BT_AUTOLOAD, "*" + BT_SCRIPT)
		push_warning("rpgmv2godot: registered BetterTerrain autoload (save the project to persist)")
