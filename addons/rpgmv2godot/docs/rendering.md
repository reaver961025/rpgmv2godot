# Cómo dibuja RPG Maker un mapa (y cómo lo reproducimos en Godot)

Fuente de verdad: `rpg_core.js` / `rmmz_core.js`, `Tilemap.Renderer._paintTiles`
(MV 1.6 y MZ). Este addon lo porta a GDScript función por función
(`RPGMVMapRenderer`) y además construye escenas TileMapLayer con el mismo
orden de dibujo (`RPGMVMapSceneBuilder`).

## Estructura de `MapXXX.json`

```json
{
  "width": 17, "height": 13,        // tamaño en casillas (48x48 px cada una)
  "tilesetId": 2,                   // entrada de Tilesets.json
  "data": [...],                    // 6 arrays de width*height:
                                     //   0..3 capas de tiles
                                     //   4   sombra (bitmask por cuadrante)
                                     //   5   region id
  "events": [ { "id":1, "x":6, "y":8, "pages":[...] } ],
  "bgm": {...}, "bgs": {...}, "parallaxName": "", ...
}
```

Una casilla `(x, y)` de la capa `L` vive en `data[L * width*height + y*width + x]`.

## El orden de pintado del motor

Para cada casilla, el motor recorre las 4 capas de tiles y decide por el
flag `0x10` (*star*) si el tile es «inferior» (debajo del jugador) o
«superior» (encima del jugador). El orden final por casilla es:

1. tiles inferiores (capas 0-3 sin star), de menor a mayor capa
2. **sombras** (z=4): la capa 4 es un bitmask de 4 bits; cada bit apaga un
   cuadrante de 24x24 con negro al 50%
3. **eventos y jugador** (sus sprites se ordenan por Y — «y-sort»)
4. tiles superiores (capas 0-3 **con** star 0x10)
5. adicionales: A2 «counter» — el flag 0x80 marca mesas: la mitad inferior
   del tile se recompone desde la fila 3 del bloque y el motor añade el
   borde de mesa salvo si encima hay un tile A3/A4

Nuestro mapeo a escenas Godot (`RPGMVMapSceneBuilder`):

```
MapRoot (Node2D, y_sort_enabled)
  Ground   (TileMapLayer, z=0)   capa 0 sin star (suelo)
  Lower    (TileMapLayer, z=1)   capas 1-3 sin star (muros A3/A4)
  Upper    (TileMapLayer, z=2)   decoración sin star
  Events   (Node2D,   z=3)       placeholders de eventos
  Overhead (TileMapLayer, z=5)   tiles con star 0x10 (sobre personajes)
```

El PNG de render usa composición directa sobre `Image` (blit de cuadrantes
de 24x24), sin GPU: funciona headless y coincide píxel a píxel con el
motor (verificado contra un renderizador de referencia en Claire's Quest,
diff ≤1 en zonas sin eventos).

## Layout de IDs de tile (global 0..8191)

| rango | página | formato |
|---|---|---|
| 0..1023 | B, C, D, E | `id = página*256 + i`; hoja 16x16 de 48px; `i<128` columna izquierda |
| 1536..2047 | A5 | hoja 8x16 de tiles «planos» |
| 2048..2815 | A1 | autotiles animados (agua/cascadas) |
| 2816..4351 | A2 | suelo autotile |
| 4352..5879 | A3 | tejados/muros |
| 5888..8191 | A4 | paredes interiores |

Dentro de A1-A4: `kind = (id - 2048) / 48`, `shape = (id - 2048) % 48`.
`kind` es global: A1=0..15, A2=16..47, A3=48..79, A4=80..127 (los nombres
de terreno de este addon son por hoja: `A2_07` = kind 23).

## Autotiles: las 3 tablas de formas

El motor compone cada casilla autotile con 4 cuadrantes de 24x24 tomados
de un bloque 96x96 de la hoja. Qué cuadrante tomar depende del «shape» y
de la tabla que aplica al kind:

- **FLOOR** (48 formas): A2 suelos, A1 agua y **tapas de muro A4**
  (filas pares). Modelo de conexión: 4 lados + 4 esquinas; una esquina
  solo conecta si las 3 casillas que la tocan (diagonal + 2 lados) son el
  mismo terreno.
- **WALL** (16 formas): A3 y lados de muro A4 (filas impares). Solo lados.
- **WATERFALL** (4 formas): cascadas A1 con kind impar ≥5. Solo
  izquierda/derecha.

`RPGMVTables.autotile_block(kind, shape, frame)` devuelve el bloque (bx,by)
de la hoja; `RPGMVTerrainPeering` mapea shape → bits de conexión (8
bools: l, t, r, b, tl, tr, bl, br) — la misma semántica que los
*peering bits* de terrenos Godot y de better-terrain.

## Animación

- Agua de superficie: ciclo `[0, 1, 2, 1]` (el frame 1 dura el doble).
- Cascadas: 3 frames apilados verticalmente en el bloque, `frame % 3`.
- En el TileSet Godot esto se emite como `animation_columns=3` con
  duraciones 0.5/1.0/0.5 s (agua) y 0.5 s (cascada).

## Sombra (capa 4)

Cada casilla tiene un byte: bits 1,2,4,8 apagan el cuadrante
tl/tr/bl/br con negro al 50%. En PNG se dibuja tras los tiles inferiores y
antes de eventos; en escenas va en la capa correspondiente.

## Eventos

`events[].pages[0].image` trae `{characterName, characterIndex, direction,
pattern, tileId}`: si `characterName != ""` se dibuja el frame frontal del
personaje (anclado al pie de la casilla), si no, el tile `tileId` del
tileset. Los nodos placeholder de las escenas guardan todo esto como
metadata (`rpgmv_character_name`, `rpgmv_direction`, ...) para que la GUI
o un agente IA los sustituya por nodos reales.
