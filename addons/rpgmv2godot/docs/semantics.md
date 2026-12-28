# Semántica de tiles para agentes de IA (bidireccional)

Objetivo: que un agente de IA **sin comprensión de imágenes** pueda tanto
*leer* un mapa (entender cómo está construido) como *dibujar* mapas nuevos
desde texto. Todo funciona con ids de terreno estables (`A2_07`) o
descripciones en texto libre.

## Catálogo semántico (`RPGMVTileSemantics`)

`RPGMV2G.tile_catalog(tileset_id)` construye (y cachea) una entrada por
tile con:

```json
{ "mv_tile_id": 2816, "ref": "A2_00", "sheet": "DarkFantasy_Outside_A2",
  "kind": 16, "shape": 0, "table": "FLOOR",
  "connections": [true,true,true,true,true,true,true,true],
  "passage": 0, "star": false, "terrain_tag": 0,
  "material": "earth", "avg_color": "9e6655",
  "description": "A2_00 floor autotile (ground covering) — shape 0:
    interior (blends with all 8 neighbors); fully walkable, no special flags" }
```

Las descripciones combinan tres fuentes (primera gana):

1. **Overrides manuales/curados**: `<juego>/semantics/<sheet>.json` —
   p. ej. `{"A2_07": "el suelo del comedor"}` o `{"mv:2864": "..."}`.
   Este es el «tileset semántico customizado» por proyecto.
2. **Estructura**: el layout RM (A1 agua/cascadas, A2 suelo, A3
   tejados, A4 muros, A5 planos, B-E objetos) + conexión del shape.
3. **Análisis de píxeles determinista**: color medio del bloque →
   material (water/grass/earth/fire/magic/dark/light/stone/wood/...).

Exportables con `RPGMV2G.export_tile_vocabulary(2, "out/")`:
`<tileset>_vocabulary.md` (tabla de terrains para IA) y
`<tileset>_catalog.json` (catálogo completo).

## Analizar un mapa (leer) — `RPGMVMapAnalyzer`

`RPGMV2G.analyze_map(map_id)` / `analyze_map_text(map_id)`:

- por capa: cobertura + terrains con nº de casillas y descripción,
  top de tiles planos, y un **mapa ASCII de materiales** (w agua, g
  hierba, s piedra, o madera, D oscuro, . vacío) — visualización
  compacta sin imágenes;
- eventos con su gráfico y transfers;
- etiquetas de región y sombras.

Un agente puede «ver» el mapa leyendo ese texto.

## Dibujar un mapa (escribir) — `RPGMVMapRecipe`

Receta JSON con ops secuenciales sobre capas 0-3:

```json
{
  "name": "plaza", "width": 20, "height": 15, "tileset": 2,
  "ops": [
    {"layer": 0, "fill": "A2_00"},
    {"layer": 0, "terrain": "A2_10", "rects": [[2,2,8,6]]},
    {"layer": 0, "terrain": "A1_05", "rects": [[0,0,20,2]]},
    {"layer": 2, "tile": "B/45", "points": [[12,3],[13,3]]},
    {"layer": 3, "erase": true, "rects": [[0,0,1,1]]}
  ],
  "events": [
    {"name": "to_inn", "x": 5, "y": 2, "character": "Actor1",
     "index": 0, "transfer": [19, 5, 6]}
  ]
}
```

- Referencias: `A2_07` (terreno), `mv:2864` (id crudo), `B/12` (tile
  plano) o texto libre (primer hit de búsqueda).
- `fill`/`terrain` pintan **regiones autotile**: cada casilla resuelve
  su shape exacta por firma de lados+esquinas (la regla RM: una esquina
  conecta si diagonal y ambos lados son el mismo terreno) y re-resuelve
  los vecinos afectados — lo mismo que el lápiz del editor de RPG Maker.
- El mapa generado se registra en el proyecto
  (`register_generated_map`): render PNG, escena, árbol y transfers
  funcionan sobre él sin tocar el juego original.
- Los eventos con `transfer` emiten el comando 201, así que aparecen en
  el buscador de transiciones.

```bash
godot --headless --path <p> -s addons/rpgmv2godot/cli/cli.gd -- \
    recipe receta.json --project <juego>
# describe / search / analyze también disponibles
```

## Flujo recomendado para un agente IA

1. `open_project` → `tile_catalog` (o `search_tiles "water"`) para elegir
   terrains por descripción;
2. `generate_map` con la receta;
3. `render_map` con `return_image=true` si el agente ve imágenes (o
   `analyze_map` del mapa generado si no);
4. iterar ajustando rects/points.
