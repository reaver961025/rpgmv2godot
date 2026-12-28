# Escenas de mapa: TileMapLayer con y-sort y z-index

`RPGMVMapSceneBuilder` genera por mapa un `.tscn` autocontenido que abre
directamente en Godot, más un PNG de verificación.

## Estructura de la escena

```
Map001_Checkpoint (Node2D, y_sort_enabled=true)
├── Ground     (TileMapLayer, z_index=0, colisión+navegación activas)
├── Layer1     (TileMapLayer, z_index=1)   # capa MV 1 sin star
├── Shadows    (TileMapLayer, z_index=2)   # cuadrantes de sombra (50% negro)
├── TableEdges (TileMapLayer, z_index=2)   # bordes de mesa A2 counter
├── Layer2     (TileMapLayer, z_index=3)   # capa MV 2 sin star
├── Layer3     (TileMapLayer, z_index=4)   # capa MV 3 sin star
├── Events     (Node2D,       z_index=3, y_sort_enabled)
│   ├── EV001_Sign (Node2D, z=priority*2+1, con metadata + Sprite2D)
│   └── EV004_ToInn (Node2D con rpgmv_transfers + is_transition)
├── Overhead0  (TileMapLayer, z_index=9)   # star 0x10 de la capa MV 0
├── Overhead1  (TileMapLayer, z_index=10)
├── Overhead2  (TileMapLayer, z_index=11)
└── Overhead3  (TileMapLayer, z_index=12)
```

- Una `TileMapLayer` **por capa MV** (y por capa star): los tiles apilados
  en una misma celda nunca se sobrescriben entre sí.
- El orden de render replica `_paintTiles`: t0, t1, sombras, borde de
  mesa, t2, t3, luego eventos (ordenados por z = `priorityType*2+1` y
  screenY = `y*48+48-shiftY`), luego los tiles star.
- `shiftY` sigue al motor (`Game_CharacterBase.shiftY`): personajes
  normales anclan 6 px por encima del borde inferior de la celda; los
  sheets de objeto (`!...`) y los tile-events, exactamente en el borde.
- Cada capa usa el **mismo** TileSet generado; el lookup tile id →
  coordenada de atlas sale del custom data `mv_tile_id` del propio
  TileSet (round-trip garantizado).

## Eventos como placeholders con sprite

Cada evento genera un `Node2D` en (x*48+24, screenY) con metadata
completa: `rpgmv_event_id/name/x/y`, página 1 (`rpgmv_character_name`,
`rpgmv_character_index`, `rpgmv_direction`, `rpgmv_pattern`,
`rpgmv_tile_id`) y, si el evento contiene *Transfer Player*, la lista
`rpgmv_transfers` + `is_transition` — lo que permite al árbol de mapas o
a un agente IA cablear las transiciones. Además, la página 1 se muestra
como `Sprite2D` (frame del sheet de personaje o tile del atlas), con el
mismo frame y posición que dibujaría el motor.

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
