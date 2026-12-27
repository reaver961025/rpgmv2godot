@tool
class_name RPGMVTransitionFinder
extends RefCounted
## Finds map-to-map transitions (Transfer Player events, code 201).

var project: RPGMVProject

func find(map_id: int = -1) -> Array:
	return []
