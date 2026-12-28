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

## Install

Copy `addons/rpgmv2godot/` into your project, enable **RPGMV2Godot** in Project Settings → Plugins (adds the `RPGMV2G` autoload + the "RPGMVImport" dock). Add [better-terrain](https://github.com/Portponky/better-terrain) alongside for its editor painting; our TileSets already carry its metadata.

## API (autoload `RPGMV2G`)

```gdscript
RPGMV2G.open_project("res://../my_mv_game")      # data/ + img/ folder
RPGMV2G.render_map_png(19, "res://out/M019.png") # Feature 1
RPGMV2G.build_tileset(2, "res://out/ts/")        # Feature 2
RPGMV2G.build_map_scene(19, "res://out/maps/")  # Feature 3 (+ .png)
RPGMV2G.build_character("Actor1", "res://out/c/")# Feature 4
RPGMV2G.build_map_tree()                        # Feature 5
RPGMV2G.find_transfers(19)                       # transitions of map 19
```

Every builder is also instantiable directly (`RPGMVMapRenderer.new()` etc. — see `addons/rpgmv2godot/`).

## CLI (headless)

```bash
godot --headless --path <godot-project> -s addons/rpgmv2godot/cli/cli.gd -- \
    render 19 --project /path/to/mv_game --out out/Map019.png
# other commands: open | render-all | tileset <id> | scene <id> | chars <name> | tree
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
  map_scene/map_scene_builder.gd   .tscn generation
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

Verified against [Claire's Quest MV](https://github.com/reaver9610/claires-quest-mv) (private): 336 maps, 6 tilesets, 1534 transitions. Tests in `tests/` run headless via `-s tests/test_*.gd`.
