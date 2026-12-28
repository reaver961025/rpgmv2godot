# Escenas de mapa: TileMapLayer con y-sort y z-index

`RPGMVMapSceneBuilder` genera por mapa un `.tscn` autocontenido que abre
directamente en Godot, más un PNG de verificación.

## Estructura de la escena

```
Map001_Checkpoint (Node2D, y_sort_enabled=true)
├── Ground    (TileMapLayer, z_index=0, colisión+navegación activas)
├── Lower     (TileMapLayer, z_index=1)
├── Upper     (TileMapLayer, z_index=2)
├── Events    (Node2D,     z_index=3)
│   ├── EV001_Sign (Node2D con metadata del evento)
│   └── EV004_ToInn (Node2D con rpgmv_transfers + is_transition)
└── Overhead  (TileMapLayer, z_index=5)   # tiles star 0x10
```

- `y_sort_enabled` en la raíz reproduce el orden por Y del motor: los
  sprites (eventos, jugador) se ordenan contra los tiles Lower/Overhead
  por su posición de pie.
- Cada capa usa el **mismo** TileSet generado; la elección de capa
  replica `_paintTiles`: capa 0 → Ground; capas 1-3 sin star → Lower
  (muros A3/A4, is_shadowing) o Upper (decoración); con star → Overhead.
- El lookup tile id → coordenada de atlas sale del custom data
  `mv_tile_id` del propio TileSet (round-trip garantizado).

## Eventos como placeholders

Cada evento genera un `Node2D` en (x*48+24, (y+1)*48) con metadata
completa: `rpgmv_event_id/name/x/y`, página 1 (`rpgmv_character_name`,
`rpgmv_character_index`, `rpgmv_direction`, `rpgmv_pattern`,
`rpgmv_tile_id`) y, si el evento contiene *Transfer Player*, la lista
`rpgmv_transfers` + `is_transition` — lo que permite al árbol de mapas o
a un agente IA cablear las transiciones.

## Condiciones de contorno

- El builder resuelve el TileSet por id de tileset del mapa (lo construye
  si hace falta) y opcionalmente guarda también el PNG del render.
- Las sombras (capa 4) quedan disponibles vía
  `RPGMVMapRenderer`; en escena se pueden reproducir con un shader de
  TileMapLayer si se desea el efecto exacto.

## API

```gdscript
RPGMV2G.build_map_scene(19, "res://out/maps/", {"png": true})
```
```bash
godot --headless --path <p> -s addons/rpgmv2godot/cli/cli.gd -- scene 19 --project <juego>
```

Salida verificada (Map001 de Claire's Quest): 328 celdas en 4 TileMapLayer
+ 15 eventos; el PNG adjunto coincide con el render del motor.
