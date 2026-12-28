# Árbol de mapas y transiciones

## MapInfos.json

Array de `{id, name, parentId, order, expanded, scrollX, scrollY}` — el
árbol del editor de RPG Maker:

- `parentId == 0` → raíz (mapas «mundo»).
- `order` ordena los hermanos.
- `RPGMVMapTree.build(project)` materializa el árbol con hijos
  ordenados y profundidad; `to_text()` lo dibuja como árbol de
  directorios con los enlaces de transición; `serialize()` lo exporta
  como JSON (lo incluye el bundle en `godot_gen/map_tree.json`).

## Transiciones: Transfer Player

`RPGMVTransitionFinder` escanea todas las páginas de todos los eventos
buscando el comando **201** (`Transfer Player`) con parámetros
`[0, mapId, x, y, direction, fade]`:

```json
{"map_id": 19, "event_id": 4, "event_name": "ToInn", "x": 6, "y": 8,
 "target_map": 23, "target_x": 5, "target_y": 6, "direction": 0, "fade": 2}
```

Claire's Quest: 336 mapas, 5 raíces, **1534 transiciones**. Estas
transiciones son las que convierten el árbol «estático» de MapInfos en
el **grafo jugable** (quién conecta con quién y en qué casilla).

## Placeholders en escenas

Cada evento con transferencia produce un nodo marcado
(`is_transition` + `rpgmv_transfers`) en la capa Events de la escena —
el punto exacto del mapa donde el jugador cambia de mapa, listo para
sustituirse por un `Area2D`/portal que instancie la escena destino.

## API / CLI

```gdscript
RPGMV2G.build_map_tree()          # -> tree (nodes, roots, transfers)
RPGMV2G.find_transfers(19)         # transiciones del mapa 19
tree.to_text()                     # árbol con enlaces
tree.serialize()                   # JSON para bundles/IA
```
```bash
godot --headless --path <p> -s addons/rpgmv2godot/cli/cli.gd -- tree --project <juego>
```
