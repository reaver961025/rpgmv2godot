@tool
class_name RPGMVCharacterBuilder
extends RefCounted
## Builds Godot character resources from RPG Maker MV/MZ character sheets.
##
## MV sheet: 8 characters (2 rows x 4 cols), each 3 animation columns
## x 4 direction rows; '$name' sheets are one big character 3 x 4.
## Engine animation: walk cycle patterns 1,2,1,0 (sprites updatePattern
## pattern() in [0..3], 3 -> 1); standing frame is pattern 1.
##
## Output per character:
##   <out>/<name>_<index>.png       sheet with just that character's 3x4
##   <out>/<name>_<index>.tres     SpriteFrames (idle + 4 walk dirs)
## plus a convenience node builder RPGMVCharacterBuilder.make_node() that
## returns an AnimatedSprite2D configured with the frames.

const TS := 48

var project: RPGMVProject
var log_lines: PackedStringArray = []

## Build resources for character sheet [code]char_name[/code].
## Returns the SpriteFrames .tres path (first character) or "".
func build(char_name: String, out_dir: String, options: Dictionary = {}) -> String:
	var sheet := project.get_character(char_name)
	if sheet == null:
		push_warning("rpgmv2godot: character sheet not found: %s" % char_name)
		return ""
	DirAccess.make_dir_recursive_absolute(out_dir)
	# "$" anywhere in the name = big single-character sheet
	# (ImageManager.isBigCharacter; covers "!$Light1" style names).
	var big := char_name.contains("$")
	var count := 1 if big else 8
	var safe := _sanitize(char_name)
	var first_tres := ""
	for i in count:
		var out_name := "%s_%d" % [safe, i] if not big else safe
		var png_path := out_dir.path_join(out_name + ".png")
		var img := _extract_character(sheet, big, i)
		if img == null:
			continue
		img.save_png(png_path)
		var frames := _build_frames(img)
		var tres_path := out_dir.path_join(out_name + ".tres")
		ResourceSaver.save(frames, tres_path)
		if first_tres == "":
			first_tres = tres_path
		log_lines.append("character %s[%d] -> %s + %s" % [char_name, i, png_path, tres_path])
	return first_tres


## Extract one character (3 cols x 4 rows of frames) as an Image.
func _extract_character(sheet: Image, big: bool, index: int) -> Image:
	var pw: int = sheet.get_width() / (3 if big else 12)
	var ph: int = sheet.get_height() / (4 if big else 8)
	var blk_x: int = 0 if big else (index % 4) * 3
	var blk_y: int = 0 if big else (index / 4) * 4
	var img := Image.create(pw * 3, ph * 4, false, Image.FORMAT_RGBA8)
	for row in 4:
		for col in 3:
			var src := Rect2i((blk_x + col) * pw, (blk_y + row) * ph, pw, ph)
			img.blit_rect(sheet, src, Vector2i(col * pw, row * ph))
	return img


## SpriteFrames with idle + walk animations per direction.
## Engine walk cycle: 1 -> 2 -> 1 -> 0 (pattern() with maxPattern 4,
## pattern 3 maps to 1), 12 fps default (animationWait for normal speed).
func _build_frames(img: Image) -> SpriteFrames:
	var frames := SpriteFrames.new()
	frames.remove_animation("default")
	var pw: int = img.get_width() / 3
	var ph: int = img.get_height() / 4
	var tex := ImageTexture.create_from_image(img)
	var dirs := {"down": 0, "left": 1, "right": 2, "up": 3}
	var cycle := [1, 2, 1, 0]
	for anim in ["idle", "walk"]:
		for d in dirs:
			var name := "%s_%s" % [anim, d]
			frames.add_animation(name)
			frames.set_animation_speed(name, 8.0 if anim == "walk" else 1.0)
			frames.set_animation_loop(name, true)
			var row: int = dirs[d]
			if anim == "idle":
				var at := AtlasTexture.new()
				at.atlas = tex
				at.region = Rect2(1 * pw, row * ph, pw, ph)
				frames.add_frame(name, at)
			else:
				for p in cycle:
					var at2 := AtlasTexture.new()
					at2.atlas = tex
					at2.region = Rect2(p * pw, row * ph, pw, ph)
					frames.add_frame(name, at2)
	return frames


## A ready-to-use node: AnimatedSprite2D with the built frames.
static func make_node(frames: SpriteFrames, walk_dir: String = "down",
		tile_pos: Vector2i = Vector2i.ZERO) -> AnimatedSprite2D:
	var n := AnimatedSprite2D.new()
	n.sprite_frames = frames
	n.animation = "idle_%s" % walk_dir
	# engine anchor: sprite centre at the cell centre, feet at bottom
	n.position = Vector2(tile_pos.x * TS + TS / 2.0, (tile_pos.y + 1) * TS - 24.0)
	return n


func _sanitize(name: String) -> String:
	var out := ""
	for c in name.strip_edges():
		if c.is_valid_identifier() or c == "_" or c == "-" or (c >= "0" and c <= "9"):
			out += c
	return out if out != "" else "Character"

