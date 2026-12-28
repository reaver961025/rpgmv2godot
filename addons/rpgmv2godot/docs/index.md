# rpgmv2godot — Documentación embebida

Addon de Godot 4 (100% GDScript) que importa proyectos de **RPG Maker MV/MZ**
y los convierte en recursos nativos de Godot: render de mapas idéntico al
motor original, TileSets con terrenos (nativos + better-terrain), escenas
TileMapLayer, personajes, árbol de mapas, purga de assets y una interfaz de
textos semánticos para agentes de IA.

## Índice de documentos

| id | contenido |
|---|---|
| `rendering` | Cómo dibuja RPG Maker un mapa (capas, autotiles, sombras) y cómo lo reproducimos |
| `tilesets` | IDs de tiles, flags, generación de TileSets, terrenos Godot + better-terrain |
| `maps` | Generación de escenas TileMapLayer (y-sort, z-index, eventos) |
| `characters` | Hojas de personajes MV -> SpriteFrames |
| `tree` | Árbol de mapas (MapInfos) y transiciones (Transfer Player) |
| `assets` | Auditoría de assets, purga y bundle de release optimizado |
| `semantics` | Semántica de tiles para IA: catálogo, recetas, análisis |
| `mcp` | Servidor MCP HTTP (JSON-RPC) con el catálogo completo de tools |
| `cli` | Referencia de la CLI headless |
| `architecture` | Arquitectura de módulos y cómo extenderla |

## Consulta desde cada frontend

- **CLI**: `godot --headless --path <proyecto> -s addons/rpgmv2godot/cli/cli.gd -- docs` (índice) o `docs rendering`.
- **GUI**: pestaña *Docs* del dock del editor (RPGMVImport).
- **MCP**: tool `get_docs` (`{name?}`) o recursos `rpgmv2godot://docs/<id>`.

## Inicio rápido (autoload `RPGMV2G`)

```gdscript
RPGMV2G.open_project("res://../mi_juego_mv")     # carpeta con data/ + img/
RPGMV2G.render_map_png(19, "res://out/M019.png") # render exacto del motor
RPGMV2G.build_tileset(2, "res://out/ts/")        # TileSet + terrains + BT
RPGMV2G.build_map_scene(19, "res://out/maps/")   # .tscn + .png
RPGMV2G.build_character("Actor1", "res://out/c/") # SpriteFrames
RPGMV2G.build_map_tree()                         # árbol + transiciones
RPGMV2G.audit_assets()                           # purga de assets
RPGMV2G.build_bundle("res://out/bundle")         # release optimizado
RPGMV2G.analyze_map_text(1)                      # análisis para IA
RPGMV2G.generate_map(receta)                     # receta -> mapa nuevo
```

## Inicio rápido (MCP)

```bash
godot --headless --path <proyecto> \
  -s addons/rpgmv2godot/mcp/mcp_server_main.gd -- --port 9877 --game <juego>
curl -X POST localhost:9877/mcp -H 'Content-Type: application/json' \
  -d '{"jsonrpc":"2.0","id":1,"method":"tools/list"}'
```

## Inicio rápido (CLI)

```bash
godot --headless --path <proyecto> -s addons/rpgmv2godot/cli/cli.gd -- \
    render 19 --project <juego> --out out/Map019.png
```

Juego de verificación: *Claire's Quest MV* (336 mapas, 7 tilesets, 1534
transiciones, 2.23 GB de assets de los que 673.7 MB no se usan).
