# Auditoría de assets, purga y bundle de release

`RPGMVAssetAuditor` responde «¿qué archivos usa realmente el juego?» y
`RPGMVBundleBuilder` produce un release ya purgado y listo para Godot.

## Qué se escanea (referencias)

| fuente | assets detectados |
|---|---|
| `Tilesets.json` `tilesetNames[0..8]` | img/tilesets |
| `Actors.json` (characterName/faceName/battlerName) | characters/faces/sv_actors |
| `Enemies.json` battlerName | enemies |
| `Animations.json` animation1/2Name + sound | animations + audio/se |
| `System.json` (títulos, battlebacks, vehículos, sonidos de sistema) | títulos/battlebacks/characters/audio |
| MapXXX.json (bgm/bgs/parallaxName, eventos con gráficos) | audio + parallaxes + characters |
| Comandos de evento (101 ShowText, 231 ShowPicture, 241-250 audio, 322 ChangeActorImages, 134 battlebacks, 281-283 vehículos) | faces/pictures/audio/sv_actors |
| `js/plugins.js` (parámetros que apuntan a archivos) | carpetas custom de plugins (img/ui, img/weather, ...) |

Siempre se conservan: `img/system`, `fonts`, `movies` (archivos del
motor referenciados solo en runtime).

## Informe

`RPGMV2G.audit_assets()` → {used (por archivo), unused, missing,
dup_groups (MD5), categories {files/used/unused/bytes}}. Claire's Quest:
3626 archivos / 2.23 GB → 2966 usados (1.57 GB), **660 sin uso (673.7
MB)**, 19 grupos de duplicados.

## Bundle de release

`RPGMV2G.build_bundle("out/", {maps, render_pngs, include_characters})`
escribe un proyecto Godot 4 completo que **a la vez** es un juego MV
adelgazado:

```
bundle/
├── project.godot          # autoloads + plugins activados
├── addons/rpgmv2godot + addons/better-terrain
├── img/ audio/ fonts/     # SOLO los assets usados
├── data/ js/plugins.js    # datos del juego (reimportables)
└── godot_gen/
    ├── tilesets/*.res     # terrains + BT + colisión + navegación
    ├── maps/*.tscn        # escenas TileMapLayer
    ├── characters/*.tres  # SpriteFrames
    ├── map_tree.json, transfers.json, audit.json
    └── README.md
```

Truco de portabilidad: los recursos se generan en `godot_gen/` con rutas
`res://godot_gen/...` y se copian con el mismo layout al bundle, así
todas las referencias siguen resolviendo al abrirlo como proyecto.

```bash
godot --headless --path <p> -s addons/rpgmv2godot/cli/cli.gd -- \
    bundle --out bundle --maps all --project <juego>
```
