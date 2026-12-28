# CLI headless de rpgmv2godot

Uso general:

```bash
GODOT=tools/godot   # binario Godot 4.4
$GODOT --headless --path <proyecto-godot> \
    -s addons/rpgmv2godot/cli/cli.gd -- <comando> [args] [--project <juego>]
```

`--project` apunta a la carpeta del juego MV/MZ (data/ + img/). Si se
omite se usa `.`.

## Comandos

| comando | qué hace |
|---|---|
| `open <dir>` | abre el proyecto y muestra nº de mapas |
| `render <id> [--out f.png]` | render exacto del motor → PNG |
| `render-all [--out-dir d]` | todos los mapas |
| `tileset <id>` | TileSet .res (terrenos + BT + colisión + nav) |
| `scene <id>` | escena .tscn + PNG |
| `chars <name>` | SpriteFrames de una hoja de personajes |
| `tree` | árbol de mapas + nº de transiciones |
| `audit` | informe de assets usados/no usados/duplicados |
| `bundle [--out d] [--maps 1,2\|all\|none] [--renders]` | release purgado para Godot |
| `describe <ts> --tile <id>\|--terrain <A2_07>` | semántica de un tile/terreno |
| `search <ts> <texto...>` | búsqueda de tiles por descripción |
| `analyze <map_id>` | análisis del mapa legible por IA |
| `recipe <file.json>` | genera mapa desde receta + render + escena |
| `serve [--port 9877]` | servidor MCP HTTP (mantiene el proceso) |
| `docs [tema]` | esta documentación (índice o tema) |

## Ejemplos

```bash
# render del mapa 19 de Claire's Quest
$GODOT --headless --path . -s addons/rpgmv2godot/cli/cli.gd -- \
    render 19 --project /ruta/claires-quest-mv --out out/Map019.png

# tileset 2 + verificación better-terrain (tests aparte)
$GODOT --headless --path . -s addons/rpgmv2godot/cli/cli.gd -- \
    tileset 2 --project <juego>

# análisis del mapa 1
$GODOT --headless --path . -s addons/rpgmv2godot/cli/cli.gd -- \
    analyze 1 --project <juego>

# servidor MCP con el juego abierto
$GODOT --headless --path . -s addons/rpgmv2godot/cli/cli.gd -- \
    serve --port 9877 --project <juego>

# documentación
$GODOT --headless --path . -s addons/rpgmv2godot/cli/cli.gd -- docs rendering
```

## Notas

- Los comandos de generación escriben en `rpgmv_out/` salvo `--out`.
- `serve` NO termina: Ctrl+C para pararlo.
- La CLI es un frontend fino: toda la lógica vive en el autoload
  `RPGMV2G` (ver `architecture.md`).
