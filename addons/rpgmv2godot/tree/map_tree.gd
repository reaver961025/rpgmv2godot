@tool
class_name RPGMVMapTree
extends RefCounted
## The RPG Maker map tree from MapInfos.json: parent/child/sibling
## relationships plus per-map transitions (Transfer Player events).
##
## MapInfos entries: {id, name, parentId, order, expanded}. parentId 0
## is the root; order is the child sort order.

var project: RPGMVProject
var nodes: Dictionary = {}   # map id -> {id,name,parent,children(PackedInt32Array),depth,order}
var roots: PackedInt32Array = []
var transfers: Array = []    # see RPGMVTransitionFinder dicts


func build(project: RPGMVProject) -> void:
        self.project = project
        nodes.clear()
        roots = PackedInt32Array()
        transfers = RPGMVTransitionFinder.new() \
                .with_project(project) \
                .find(-1)
        var children := {}  # parent id -> [ids]
        for e in project.map_infos:
                if e is Dictionary and int(e.get("id", -1)) >= 0:
                        var id := int(e["id"])
                        var parent := int(e.get("parentId", 0))
                        nodes[id] = {
                                "id": id,
                                "name": str(e.get("name", "")),
                                "parent": parent,
                                "order": int(e.get("order", 0)),
                                "children": PackedInt32Array(),
                        }
                        if not children.has(parent):
                                children[parent] = []
                        children[parent].append(id)
        # attach sorted children
        for pid in children:
                var arr: Array = children[pid]
                arr.sort_custom(func(a, b): return nodes[a]["order"] < nodes[b]["order"])
                if nodes.has(pid):
                        nodes[pid]["children"] = PackedInt32Array(arr)
                if pid == 0:
                        roots = PackedInt32Array(arr)
        # depths
        _assign_depth(roots, 0)


func _assign_depth(ids: PackedInt32Array, depth: int) -> void:
        for id in ids:
                if nodes.has(id):
                        nodes[id]["depth"] = depth
                        _assign_depth(nodes[id]["children"], depth + 1)


## All transitions touching [code]map_id[/code] (or all when -1).
func transitions_for(map_id: int = -1) -> Array:
        if map_id < 0:
                return transfers
        var out: Array = []
        for t in transfers:
                if int(t["map_id"]) == map_id or int(t["target_map"]) == map_id:
                        out.append(t)
        return out


## Directory-tree text render (for docs / the dock tree).
func to_text() -> String:
        var out := ""
        for id in roots:
                out += _render_node(id, "")
        return out


func _render_node(id: int, indent: String) -> String:
        var n: Dictionary = nodes[id]
        var line := "%sMap%03d %s" % [indent, id, n["name"]]
        # transitions out of this map
        var trs := transitions_for(id)
        var links: Array = []
        for t in trs:
                if int(t["map_id"]) == id:
                        links.append("-> Map%03d (%d,%d)" % [int(t["target_map"]), int(t["x"]), int(t["y"])])
        if not links.is_empty():
                line += "  " + " ".join(links)
        var s := line + "\n"
        for child in n["children"]:
                s += _render_node(child, indent + "  ")
        return s


## Placeholder markers for transitions (for scene generation):
## [{map_id, event_id, event_name, x, y, target_map, target_x, target_y,
##   direction, fade}]
func placeholders(map_id: int) -> Array:
        return transitions_for(map_id)


## JSON-serializable form of the whole tree (for bundles / MCP / AI agents):
## {nodes: {id: {id,name,parent,children,depth,order}}, roots: [ids],
##  transfers: [...]}
func serialize() -> Dictionary:
        var nodes_out := {}
        for id in nodes:
                var n: Dictionary = nodes[id]
                nodes_out[id] = {
                        "id": n["id"],
                        "name": n["name"],
                        "parent": n["parent"],
                        "order": n["order"],
                        "depth": n.get("depth", 0),
                        "children": Array(n["children"]),
                }
        return {
                "nodes": nodes_out,
                "roots": Array(roots),
                "transfers": transfers,
        }
