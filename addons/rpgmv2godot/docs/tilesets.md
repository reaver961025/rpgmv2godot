# TileSets: del tileset de RPG Maker al TileSet de Godot

`RPGMVTilesetBuilder` convierte una entrada de `Tilesets.json` en un recurso
TileSet de Godot 4 con terrenos, better-terrain, colisiones y navegación.

## Datos de entrada

```json
{ "id": 2, "name": "Outside",
  "tilesetNames": ["DarkFantasy_Outside_A1", "..._A2", "..._A3", "..._A4",
                   "..._A5", "..._B", "..._C", "..._D", "..._E"],
  "flags": [ ... ] }        // array de 8192 flags, indexado por tile id
```

`tilesetNames[0..8]` = A1..A5, B..E. Bits de `flags`:

| bit | significado |
|---|---|
| 0x01/0x02/0x04/0x08 | bloquea paso abajo/izquierda/derecha/arriba (1 = IMPASABLE) |
| 0x10 | star: se dibuja sobre los personajes |
| 0x20 | escalera |
| 0x40 | arbusto |
| 0x80 | counter/mesa (composición A2) |
| 0x100 | suelo que daña |
| 0xF000 | terrain tag (nibble alto) |

## El atlas «desplegado»

Godot no entiende los bloques 96x96 de RPG Maker, así que el builder
**pre-compone** cada variante: para cada (kind, shape) de A1-A4 genera un
tile 48x48 ya resuelto («unfolded atlas»). Los tiles A5 y B-E se copian
tal cual. El atlas resultante alimenta un único
`TileSetAtlasSource` (`texture_region_size = 48x48`).

Cada tile lleva custom data de ida y vuelta al mundo RPG Maker:

`passage` (flags & 0xF), `mv_flags`, `terrain_tag`, `mv_tile_id`,
`sheet`, `kind`, `shape`.

## Terrenos nativos de Godot

Un *terrain set* por cada autotile kind presente (hasta 128:

- `A1_00..A1_15`, `A2_00..A2_31`, `A3_00..A3_31`, `A4_00..A4_47`).
- Suelos (tabla FLOOR): modo `MATCH_CORNERS_AND_SIDES`.
- Muros/cascadas (WALL/WATERFALL): modo `MATCH_SIDES`.
- Cada tile declara su terreno (0 de su set) y sus *peering bits* según
  la conexión del shape: los 8 vecinos conectados esperan ese mismo
  terreno (esquinas: enum values 3/7/11/15; lados: 0/4/8/12).

Pintar con estos terrenos en el editor de Godot reproduce la elección de
tiles del editor de RPG Maker (verificado con better-terrain en
`tests/test_bt.gd`: interior → shape 0, bordes → shapes de borde).

## better-terrain (dependencia incluida)

El addon **better-terrain** de Portponky (dominio público) va incluido en
`addons/better-terrain/` y se registra como autoload `BetterTerrain`.
Todos los TileSets generados llevan el mismo dato en su formato:

- TileSet meta `_better_terrain` = `{terrains: [[nombre, color,
  MATCH_TILES, [], {}], ...], decoration: [...], version: "0.2"}`
- TileData meta `_better_terrain` = `{type: índice_de_terreno,
  <celda_de_peering>: [índice_de_terreno]}` por cada lado/esquina
  conectado

En tilesets cuadrados MATCH_TILES acepta las 8 celdas de peering — el
mismo modelo de conexión que los terrenos nativos: **ambos sistemas
eligen el mismo tile para la misma vecindad**. `RPGMVBetterTerrainCompat`
expone `verify_tileset`, `paint_area`, `erase_area`, `repair_tileset`
sobre el plugin real; `RPGMV2G.verify_better_terrain(path)` hace la
auditoría desde la API.

## Colisiones

Los bits de paso se convierten en polígonos de la capa física 0:
- 0x0F → cuadrado completo.
- bits parciales → franjas de 12px por dirección bloqueada (los pasos
  unidireccionales de RPG Maker sobreviven: ríos cruzables solo desde
  un lado, acantilados, etc.).

## Navegación

Los tiles totalmente transitables llevan un `NavigationPolygon` (cuadrado
central 12..36) en la capa de navegación 0, apto para `NavigationAgent2D`.

## Animación

Ver `rendering.md`: agua 0.5/1.0/0.5 s, cascadas 0.5 s, embebido en el
TileSet con `animation_columns = 3`.

## CLI / API

```bash
godot --headless --path <p> -s addons/rpgmv2godot/cli/cli.gd -- tileset 2 --project <juego>
```
```gdscript
RPGMV2G.build_tileset(2, "res://out/")          # -> Outside.res + Outside.png
RPGMV2G.verify_better_terrain("res://out/Outside.res")
RPGMVBetterTerrainCompat.paint_area(tile_map_layer, "A2_07", Rect2i(4,4,8,6))
```
