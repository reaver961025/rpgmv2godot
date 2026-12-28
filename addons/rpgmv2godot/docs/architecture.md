# Arquitectura de rpgmv2godot

## Principio: una biblioteca, varios frontends

Toda la funcionalidad son clases GDScript con API pública
(`class_name`, `RefCounted`) agrupadas por carpeta. Los frontends (CLI,
dock del editor, MCP) son capas finas que llaman a lo mismo:

```
addons/rpgmv2godot/
  api/rpgmv2godot.gd        facade/autoload RPGMV2G (punto de entrada)
  core/project.gd           RPGMVProject: carga data/ + img/ (MV y MZ)
  core/tile_codec.gd        layout de tile ids + flags
  core/tables.gd            tablas FLOOR/WALL/WATERFALL + animación agua
  render/map_renderer.gd    port de _paintTiles → Image/PNG
  tileset_builder/tileset_builder.gd         atlas + TileSet (.res)
  tileset_builder/terrain_peering.gd         shape → peering bits
  tileset_builder/better_terrain_compat.gd   driver del plugin vendido
  map_scene/map_scene_builder.gd             escenas TileMapLayer
  characters/character_builder.gd            SpriteFrames + nodos
  tree/map_tree.gd, tree/transition_finder.gd árbol + transiciones
  assets/asset_auditor.gd  purga: referencias usadas/no usadas/duplicados
  assets/bundle_builder.gd release bundle (proyecto Godot purgado)
  semantics/tile_semantics.gd catálogo semántico + vocabulario IA
  semantics/map_recipe.gd   receta de texto → mapa (autoshaping RM)
  semantics/map_analyzer.gd mapa → informe legible por IA
  mcp/http_server.gd        HTTP/1.1 puro (TCPServer)
  mcp/mcp_server.gd         endpoint MCP JSON-RPC (19 tools)
  mcp/mcp_server_main.gd    entrada standalone del servidor
  cli/cli.gd                CLI headless
  editor/import_dock.gd    GUI del editor (tabs Importar/Docs/MCP)
  docs/                     esta documentación embebida
addons/better-terrain/     dependencia vendida (Portponky, dominio público)
tests/test_*.gd            tests headless (requieren un juego real)
```

## Flujo de datos

1. `RPGMVProject` parsea `Tilesets.json`, `MapInfos.json`, `System.json`,
   y los mapas bajo demanda (con caché y `drop_map` para proyectos
   grandes).
2. Los builders consumen el proyecto y escriben artefactos: PNG, .res,
   .tscn, .tres, JSON. Todo con rutas `res://` relativas al proyecto
   Godot host (portables al bundle).
3. La semántica y las recetas comparten el modelo de conexión de
   `RPGMVTerrainPeering`/`RPGMVBetterTerrainCompat` (la misma firma
   l-t-r-b+esquinas) — de ahí que pintar con better-terrain, con
   terrenos nativos o con recetas de texto dé el mismo resultado.

## Cómo extender

- **Nueva función**: crea un módulo `RefCounted` con `class_name`, añade
  un método de fachada en `api/rpgmv2godot.gd`, un comando CLI, una
  tool MCP (`mcp_server.gd` → `_tools_list` + `_call_tool`) y un botón
  del dock.
- **Nuevos formatos** (VX Ace, MZ-specific): `core/` es el punto de
  entrada (codec + tablas); los builders ya son agnósticos al motor.
- **Tests**: `tests/test_<feature>.gd` corre
  `godot --headless --path . -s tests/test_X.gd` con `RPGMV_GAME` (o
  `../game`) apuntando a un juego real.

## Decisiones de diseño

- GDScript puro (requisito): sin GDExtension, sin dependencias externas;
  better-terrain se vende (vendor) con su licencia.
- Recursos binarios (.res) para TileSets grandes (miles de TileData).
- Un solo atlas desplegado por tileset: Godot necesita tiles 48x48 ya
  compuestos, y el catálogo semántico comparte coordenadas.
- El bundle reproduce el layout `res://godot_gen/...` para que las
  referencias externas de .tscn/.tres sigan resolviendo.
