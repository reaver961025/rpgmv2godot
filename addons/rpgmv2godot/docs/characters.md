# Personajes: hojas MV → recursos Godot

`RPGMVCharacterBuilder` convierte una hoja `img/characters/<name>.png` en
recursos por personaje.

## Formato de hoja MV

- **Hoja estándar**: 8 personajes (2 filas x 4 columnas), cada uno 3
  columnas (frames) x 4 filas (direcciones: abajo, izquierda, derecha,
  arriba) de 48x48 → 144x192 por personaje. Hoja 576x384 típica.
- **Prefijo `$`** (`$BigMonster`): una sola «figura grande» de 3x4
  (frames de 96x96... el tamaño real se deduce de la hoja).
- **Prefijo `!`** (`!Door1`, `!Other2`): objetos animados; el motor no
  aplica el offset vertical del «busteado»; se tratan como tiles
  animables (no se recorta el 6px de pie).
- El prefijo puede combinarse y va codificado en el nombre del archivo.

## Animación del motor

Ciclo de andar `pattern 1 → 2 → 1 → 0` (rmmz: `maxPattern 4`, el pattern
3 se mapea a 1); el frame de pie es el 1. `animationWait` de velocidad
normal = 12 fps.

## Recursos generados

Por personaje `i` de la hoja:

- `<name>_<i>.png`: sub-hoja 3x4 del personaje.
- `<name>_<i>.tres`: `SpriteFrames` con las animaciones
  `idle_{down|left|right|up}` (frame 1) y `walk_{dir}` (ciclo 1,2,1,0 a
  8 fps), listas para `AnimatedSprite2D`.

`RPGMVCharacterBuilder.make_node(frames, "down", Vector2i(x, y))` devuelve
un `AnimatedSprite2D` ya anclado como el motor: centro de la casilla,
pies a 24px del fondo de la casilla.

## API / CLI

```gdscript
RPGMV2G.build_character("Actor1", "res://out/c/")
RPGMVCharacterBuilder.make_node(load("res://out/c/Actor1_0.tres"))
```
```bash
godot --headless --path <p> -s addons/rpgmv2godot/cli/cli.gd -- chars Actor1 --project <juego>
```

Verificado con Actor1 (8 personajes) y `!Other2` (hoja grande) de
Claire's Quest.
