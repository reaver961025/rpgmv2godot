@tool
class_name RPGMVDocs
extends RefCounted
## Embedded documentation access for all frontends (CLI `docs` command,
## editor dock Docs tab, MCP get_docs tool + resources).
##
## Docs live in addons/rpgmv2godot/docs/*.md (Spanish). Every frontend
## exposes the same ids: index, rendering, tilesets, maps, characters,
## tree, assets, semantics, mcp, cli, architecture.

const DOCS_DIR := "res://addons/rpgmv2godot/docs"


## All doc ids (file basenames, sorted).
static func list_docs() -> Array:
        var out: Array = []
        var da := DirAccess.open(DOCS_DIR)
        if da == null:
                if FileAccess.file_exists("res://README.md"):
                        out.append("README")
                return out
        da.list_dir_begin()
        var f := da.get_next()
        while f != "":
                if f.ends_with(".md"):
                        out.append(f.get_basename())
                f = da.get_next()
        da.list_dir_end()
        out.sort()
        return out


## Doc titles (first `# ` line) for indexes.
static func doc_title(doc_id: String) -> String:
        var text := get_doc(doc_id)
        if text == "":
                return doc_id
        for line in text.split("\n"):
                if line.begins_with("# "):
                        return line.substr(2).strip_edges()
        return doc_id


## Full markdown content of a doc ("" when missing).
static func get_doc(doc_id: String) -> String:
        var path := DOCS_DIR + "/" + doc_id + ".md"
        if not FileAccess.file_exists(path):
                if doc_id == "README" or doc_id == "index":
                        for fallback in ["res://README.md", DOCS_DIR + "/index.md"]:
                                if FileAccess.file_exists(fallback):
                                        return FileAccess.get_file_as_string(fallback)
                return ""
        return FileAccess.get_file_as_string(path)


## The index text: TOC + titles.
static func index_text() -> String:
        var out := "DOCUMENTACIÓN EMBEBIDA — rpgmv2godot\n\n"
        for id in list_docs():
                out += "%-14s %s\n" % [id, doc_title(id)]
        out += "\nConsulta: CLI `docs <id>` | MCP get_docs {name: id} | dock Docs tab.\n"
        return out


## Simple full-text search across docs: returns [{id, line_no, line}].
static func search_docs(query: String, limit: int = 25) -> Array:
        var q := query.to_lower()
        var out: Array = []
        for id in list_docs():
                var text := get_doc(id)
                if text == "":
                        continue
                var lines := text.split("\n")
                for i in lines.size():
                        if lines[i].to_lower().contains(q):
                                out.append({"id": id, "line_no": i + 1,
                                                "line": lines[i].strip_edges()})
                                if out.size() >= limit:
                                        return out
        return out


## Markdown -> BBCode for RichTextLabel (headings, code fences, inline
## code, bold, tables, lists, links kept as text).
static func to_bbcode(md: String) -> String:
        var out := ""
        var in_code := false
        for raw_line in md.split("\n"):
                var line: String = raw_line
                if line.strip_edges().begins_with("```"):
                        in_code = not in_code
                        out += "[kbd]" if in_code else "[/kbd]\n"
                        continue
                if in_code:
                        out += line + "\n"
                        continue
                if line.begins_with("### "):
                        out += "[b]%s[/b]\n" % line.substr(4)
                        continue
                if line.begins_with("## "):
                        out += "[b]%s[/b]\n" % line.substr(3)
                        continue
                if line.begins_with("# "):
                        out += "[b][color=#e0b062]%s[/color][/b]\n" % line.substr(2)
                        continue
                if line.begins_with("|"):
                        out += line + "\n"   # tables render as monospace-ish text
                        continue
                var bold := line.replace("**", "[b]").replace("**", "[/b]")
                # replace second ** pair correctly: GDScript replace is global;
                # count pairs and alternate
                bold = _alternate_bold(line)
                var inline := _inline_code(bold)
                out += inline + "\n"
        return out


static func _alternate_bold(line: String) -> String:
        var out := ""
        var open_b := true
        var i := 0
        while i < line.length():
                if line.substr(i, 2) == "**":
                        out += "[b]" if open_b else "[/b]"
                        open_b = not open_b
                        i += 2
                else:
                        out += line[i]
                        i += 1
        return out


static func _inline_code(line: String) -> String:
        var out := ""
        var open_c := true
        var i := 0
        while i < line.length():
                if line[i] == "`":
                        out += "[code]" if open_c else "[/code]"
                        open_c = not open_c
                        i += 1
                else:
                        out += line[i]
                        i += 1
        return out
