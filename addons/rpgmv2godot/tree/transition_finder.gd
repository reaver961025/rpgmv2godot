@tool
class_name RPGMVTransitionFinder
extends RefCounted
## Finds map-to-map transitions: "Transfer Player" event commands
## (code 201) inside event pages, including inside conditional
## branches (indented commands are already flat in the list).

var project: RPGMVProject


func with_project(p: RPGMVProject) -> RPGMVTransitionFinder:
	project = p
	return self


## All transfers: [{map_id, event_id, event_name, x, y, target_map,
## target_x, target_y, direction, fade}]. When [code]only_map[/code] >= 0
## only that source map is scanned.
func find(only_map: int = -1) -> Array:
	var out: Array = []
	if project == null:
		return out
	var ids := project.map_ids() if only_map < 0 else PackedInt32Array([only_map])
	for map_id in ids:
		var m: Dictionary = project.get_map(map_id)
		if m.is_empty():
			continue
		for e in m.get("events", []):
			if not (e is Dictionary) or e.is_empty():
				continue
			var pages: Array = e.get("pages", [])
			for pi in pages.size():
				var page: Dictionary = pages[pi] if pages[pi] is Dictionary else {}
				if page.is_empty():
					continue
				for cmd in page.get("list", []):
					if not (cmd is Dictionary):
						continue
					if int(cmd.get("code", 0)) == 201:
						var prm: Array = cmd.get("parameters", [])
						if prm.size() >= 3 and int(prm[0]) == 0:
							out.append({
								"map_id": map_id,
								"event_id": int(e.get("id", 0)),
								"event_name": str(e.get("name", "")),
								"x": int(e.get("x", 0)),
								"y": int(e.get("y", 0)),
								"page": pi,
								"target_map": int(prm[1]),
								"target_x": int(prm[2]),
								"target_y": int(prm[3]),
								"direction": int(prm[4]) if prm.size() > 4 else 0,
								"fade": int(prm[5]) if prm.size() > 5 else 0,
							})
	return out
