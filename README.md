# rpgmv2godot

Godot 4 addon (pure GDScript) to import **RPG Maker MV / MZ** projects: render maps natively, build TileSet resources with Godot-native terrains + better-terrain compatibility, collisions and navigation, generate complete TileMapLayer map scenes, character resources, and the map tree with transition placeholders.

Designed as a **library with APIs** (autoload singletons + builder classes) so a CLI (headless), the editor dock (GUI), or an MCP server can all drive the same pipeline.

## Features

1. **Native map rendering to PNG** — `RPGMVMapRenderer` reproduces the MV engine's `Tilemap.Renderer._paintTiles` exactly: 4 map layers split into lower/upper by the star flag, shadow quadrants (50% black), A2 counter/table composition + table edge, FLOOR/WALL/WATERFALL autotile shape tables, animated water `[0,1,2,1]`, waterfall frame stacking, event sprites. Verified pixel-identical to a reference Python renderer on *Claire's Quest* (336 maps).
2. **TileSet generation** — `RPGMVTilesetBuilder` builds one atlas PNG + a binary TileSet `.res`:
   - "unfolded" autotile atlas: every (kind, shape) pre-composed as a 48×48 tile
   - **Godot-native terrains** (128 terrain sets; `MATCH_CORNERS_AND_SIDES` floors, `MATCH_SIDES` walls/waterfalls) with per-tile peering bits
   - **better-terrain compatible** `_better_terrain` metadata (TileSet + TileData) so the plugin can paint/repair maps
   - **collision polygons** from MV passage bits (full square, or 12px strips per blocked direction — one-way passages survive)
   - **navigation polygons** on walkable tiles
   - custom data layers `passage`, `mv_flags`, `terrain_tag`, `mv_tile_id` (round-trip to MV tile ids), `sheet`, `kind`, `shape`
   - animated water: engine-exact per-frame durations (0.5, 1.0, 0.5 s; waterfalls 0.5 s each)
3. **Map scenes** — `RPGMVMapSceneBuilder` generates `MapXXX - Name.tscn` (+ optional PNG): root `Node2D` with `y_sort_enabled`, TileMapLayer children `Ground (z0) / Lower (z1) / Upper (z2) / Overhead (z5 for MV star tiles)`, event placeholder nodes carrying full metadata + transfer targets.
4. **Character resources** — `RPGMVCharacterBuilder` splits MV character sheets into per-character 3×4 frame PNGs + `SpriteFrames` (idle + walk per direction, engine walk cycle `1,2,1,0`), plus `make_node()` for ready `AnimatedSprite2D` nodes with the engine anchor.
5. **Map tree** — `RPGMVMapTree` / `RPGMVTransitionFinder`: parent/child/sibling hierarchy from `MapInfos.json` and every **Transfer Player** event (code 201) as `{map_id, x, y, target_map, target_x, target_y, ...}` — transition placeholders for map wiring.

8. **MCP HTTP server (pure GDScript)** — `RPGMVMCPServer` + `RPGMVHttpServer` (`TCPServer`/`StreamPeerTCP`, no external deps): Streamable-HTTP MCP endpoint at `POST /mcp` (JSON-RPC 2.0: `initialize` with session id, `notifications/*` → 202, `ping`, `tools/list` **19 tools**, `tools/call`, `resources/list`+`read` on embedded docs, `prompts/list`+`get`; `GET` → 405). The tools expose the whole pipeline — open_project, list_maps, map_tree, transfers, render_map (optionally returning a **base64 image block** for vision agents), build_tileset/scene/character, tile_catalog, describe_tile, search_tiles, analyze_map, generate_map, audit_assets, build_bundle, verify_better_terrain, get_docs. Start it with the CLI `serve` command, the editor dock, or standalone:

```bash
godot --headless --path <godot-project> \
    -s addons/rpgmv2godot/mcp/mcp_server_main.gd -- --port 9877 --game /path/to/mv_game
curl -X POST localhost:9877/mcp -H 'Content-Type: application/json' \
    -d '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"describe_tile","arguments":{"tileset_id":2,"tile":"A1_05"}}}'
```

7. **Tile semantics (AI-facing, bidirectional)** — every tile of a tileset gets a *text description* (autotile group, connection semantics, passage, material from deterministic pixel analysis, custom overrides via `<game>/semantics/<sheet>.json`), exported as `*_vocabulary.md` + `*_catalog.json`:
   - **generate**: `RPGMVMapRecipe.generate()` draws a NEW map from a JSON recipe of terrain refs (`{"layer":0,"fill":"A2_00"},{"terrain":"A2_01","rects":[[3,3,5,4]]}`), auto-shaping regions exactly like the RM editor (corner/side signatures, neighbor re-solving) — then render PNG / build scene / find transfers on it, all through the same pipeline;
   - **analyze**: `RPGMVMapAnalyzer.analyze_map()` turns an existing map into an AI-readable report (per-layer terrain usage with descriptions, material ASCII maps, events, transitions). — `RPGMVAssetAuditor` scans every data JSON + event command + `plugins.js` parameter to classify which `img/` `audio/` `fonts/` files the game can ever load (unused assets, MD5 duplicate groups, referenced-but-missing), then `RPGMVBundleBuilder.build()` emits a **purged release bundle** that is simultaneously a runnable Godot project and a slimmed MV game: only used assets, full `data/`, both addons, and `godot_gen/` (TileSets, map scenes, SpriteFrames, `map_tree.json`, `transfers.json`, `audit.json`). On *Claire's Quest*: 3626 files (2.23 GB) → 2966 used / 660 unused (**673.7 MB purged**, e.g. 107 unused BGMs, 98 unused battlebacks, 140 unused enemy sprites) + 19 duplicate groups.

## Install

Copy `addons/rpgmv2godot/` **and** `addons/better-terrain/` (the vendored dependency) into your project, then enable **RPGMV2Godot** in Project Settings → Plugins (adds the `RPGMV2G` autoload + the "RPGMVImport" dock and registers the `BetterTerrain` autoload of the vendored plugin).

### better-terrain dependency (vendored)

[better-terrain](https://github.com/Portponky/better-terrain) (public domain, `addons/better-terrain/LICENSE.md`) is vendored as a hard dependency: every TileSet we generate is configured for better-terrain **exactly the same way it is configured for Godot's native terrain system** — same terrain per autotile block, same connection model, so either system can paint or repair maps:

- TileSet meta `_better_terrain` = `{terrains: [[name, color, MATCH_TILES, [], {}], …], decoration: […], version: "0.2"}`
- TileData meta `_better_terrain` = `{type: <terrain index>, <peering cell>: [<terrain index>]}` for each connected side/corner (MATCH_TILES on square tilesets accepts all 8 peering cells — the same 8-connection model of the native `MATCH_CORNERS_AND_SIDES` terrains)
- terrain names are stable ids: `A1_00…A1_15`, `A2_00…A2_31`, `A3_00…A3_31`, `A4_00…A4_47` (per-sheet block numbers)

`RPGMVBetterTerrainCompat` (tileset_builder/better_terrain_compat.gd) drives the **real vendored plugin**:

```gdscript
RPGMV2G.verify_better_terrain("res://out/Outside.res")   # metadata audit via plugin code
RPGMVBetterTerrainCompat.paint_area(tile_map_layer, "A2_07", Rect2i(4, 4, 8, 6))  # paint + solve
RPGMVBetterTerrainCompat.erase_area(tile_map_layer, Rect2i(6, 5, 2, 1))           # erase + re-solve
RPGMVBetterTerrainCompat.repair_tileset(tile_set)                                  # stale meta repair
```

Verified on *Claire's Quest* `tests/test_bt.gd`: the vendored plugin's solver reproduces the exact RPG Maker autotile shape selection — interior cells → shape 0, edges/corners → the RM edge shapes, floor corners follow the RM corner rule (diagonal + both sides same terrain), walls connect by sides only.

## API (autoload `RPGMV2G`)

```gdscript
RPGMV2G.open_project("res://../my_mv_game")      # data/ + img/ folder
RPGMV2G.render_map_png(19, "res://out/M019.png") # Feature 1
RPGMV2G.build_tileset(2, "res://out/ts/")        # Feature 2
RPGMV2G.build_map_scene(19, "res://out/maps/")  # Feature 3 (+ .png)
RPGMV2G.build_character("Actor1", "res://out/c/")# Feature 4
RPGMV2G.build_map_tree()                        # Feature 5
RPGMV2G.find_transfers(19)                       # transitions of map 19
RPGMV2G.audit_assets()                          # unused/duplicate report
RPGMV2G.build_bundle("res://out/bundle")        # purged Godot release bundle
RPGMV2G.tile_catalog(2)                         # semantic tile catalog
RPGMV2G.describe_tile(2, 2816)                  # tile -> text
RPGMV2G.search_tiles(2, "waterfall")            # text -> tiles
RPGMV2G.analyze_map_text(1)                     # map -> AI-readable text
RPGMV2G.generate_map(recipe)                     # text recipe -> new map
RPGMV2G.export_tile_vocabulary(2, "res://out")  # AI vocabulary + catalog
```

Every builder is also instantiable directly (`RPGMVMapRenderer.new()` etc. — see `addons/rpgmv2godot/`).

## Embedded documentation (Spanish)

`addons/rpgmv2godot/docs/` ships 11 reference documents — how RPG Maker draws/handles maps and how this addon reproduces it in Godot — consultable from **every frontend**: CLI `docs <topic>` (index with `docs`), the editor dock **Docs tab** (markdown → BBCode viewer with search), and the MCP `get_docs` tool + `rpgmv2godot://docs/*` resources. Topics: `index`, `rendering` (the MV paint pipeline: layers/star/shadow/autotile tables/animations vs our z-index scheme), `tilesets` (tile ids, flags, terrains + better-terrain + collisions + navigation), `maps`, `characters`, `tree`, `assets` (audit/purge/bundle), `semantics` (AI guide: catalog, recipes, analyzer), `mcp`, `cli`, `architecture`.

## CLI (headless)

```bash
godot --headless --path <godot-project> -s addons/rpgmv2godot/cli/cli.gd -- \
    render 19 --project /path/to/mv_game --out out/Map019.png
# other commands: open | render-all | tileset <id> | scene <id> | chars <name> |
#   tree | audit | bundle | describe | search | analyze | recipe | serve |
#   docs [tema]
```

## Architecture

```
addons/rpgmv2godot/
  api/rpgmv2godot.gd        autoload facade (frontend-agnostic API)
  core/project.gd           MV/MZ project loader (data/, img/, caches)
  core/tile_codec.gd         MV tile id layout + flags decoding
  core/tables.gd             FLOOR/WALL/WATERFALL shape tables (rmmz_core.js)
  render/map_renderer.gd    _paintTiles port -> Image/PNG
  tileset_builder/…          atlas + TileSet + terrains + collisions + nav
  tileset_builder/better_terrain_compat.gd  vendored better-terrain driver
  map_scene/map_scene_builder.gd   .tscn generation
  assets/asset_auditor.gd         used/unused/duplicate asset scan
  assets/bundle_builder.gd        purged release bundle builder
  semantics/tile_semantics.gd     AI tile catalog/descriptions/overrides
  semantics/map_recipe.gd         text recipe -> map (RM-editor autoshaping)
  semantics/map_analyzer.gd       map -> AI-readable analysis
  mcp/http_server.gd              pure-GDScript HTTP server
  mcp/mcp_server.gd              MCP JSON-RPC endpoint (19 tools)
  mcp/mcp_server_main.gd          standalone server entry
  characters/character_builder.gd  SpriteFrames + nodes
  tree/map_tree.gd, tree/transition_finder.gd
  editor/import_dock.gd     editor GUI (dock)
  cli/cli.gd                headless CLI entry
```

Frontends (CLI / editor dock / future MCP) are thin wrappers over the same autoload API — no business logic in the frontends.

## References

- [rpgmaker2godot](https://github.com/ultra-sonic-28/rpgmaker2godot) (Python): tile id layout, flags semantics, shape→peering-bit tables (solver-verified), unfolded-atlas approach.
- [rpgodot_mkr](https://github.com/barnstorm/rpgodot_mkr) (GDScript): MV tilesheet decoding layout, atlas source organization, custom-data-layer patterns, TileSet metadata conventions.
- [better-terrain](https://github.com/Portponky/better-terrain): metadata format (`_better_terrain` TileSet/TileData meta) reproduced for compatibility.
- MV engine: `rpg_core.js` / `rmmz_core.js` `Tilemap.Renderer._paintTiles` (rendering), `rpg_objects.js` (pattern cycle 1,2,1,0), `Map001.json`/`MapInfos.json`/`Tilesets.json` schemas.

## Test game

Verified against [Claire's Quest MV](https://github.com/reaver9610/claires-quest-mv) (private): 336 maps, 6 tilesets, 1534 transitions. Tests in `tests/` run headless via `-s tests/test_*.gd` (set `RPGMV_GAME` to the game folder, or place it at `../game`).
