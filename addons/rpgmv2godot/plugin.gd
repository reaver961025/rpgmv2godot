@tool
extends EditorPlugin
## RPGMV2Godot editor plugin: adds the "RPG MV Import" dock.

func _enter_tree() -> void:
	add_custom_type("RPGMVCharacterNode", "AnimatedSprite2D", preload("characters/character_builder.gd"), null) if false else null


func _ready() -> void:
	var dock := preload("editor/import_dock.gd").new()
	add_control_to_dock(DOCK_SLOT_LEFT_UL, dock)


func _exit_tree() -> void:
	pass
