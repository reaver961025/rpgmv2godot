# Servidor MCP (Model Context Protocol) en GDScript puro

`RPGMVMCPServer` expone toda la funcionalidad del addon por HTTP+JSON-RPC
para que un agente de IA maneje el sistema: abrir proyectos, renderizar,
generar recursos, analizar, dibujar mapas con recetas y purgar assets.

## Arranque

```bash
# standalone (recomendado para agentes):
godot --headless --path <proyecto> \
  -s addons/rpgmv2godot/mcp/mcp_server_main.gd -- --port 9877 --game <juego>

# desde la CLI:
godot --headless --path <p> -s addons/rpgmv2godot/cli/cli.gd -- serve --port 9877
# o desde el editor: botón «MCP server» del dock RPGMVImport
```

Bind por defecto `127.0.0.1`. Flags: `--port`, `--game <dir>`, `--bind <ip>`.

## Transporte y protocolo

- `POST /mcp` con un mensaje JSON-RPC 2.0 (Streamable HTTP sin SSE).
- `GET /mcp` → 405 (no ofrecemos stream SSE).
- `initialize` devuelve `protocolVersion 2025-06-18`, capabilities
  (tools/resources/prompts) y el header `Mcp-Session-Id` (no se exige).
- `notifications/*` → 202 vacío. `DELETE /mcp` reinicia la sesión.

Métodos: `initialize`, `notifications/initialized`, `ping`, `tools/list`,
`tools/call`, `resources/list`, `resources/read`, `prompts/list`,
`prompts/get`.

## Tools (19)

| tool | argumentos | devuelve |
|---|---|---|
| `server_info` | — | versión, uptime, proyecto |
| `open_project` | `dir` | nº de mapas, MV/MZ |
| `project_info` | — | título, mapas, tilesets |
| `list_maps` | `limit?` | id/nombre/tamaño/tileset/eventos |
| `map_tree` | — | árbol con transiciones |
| `transfers` | `map_id?` | Transfer Player del mapa o de todos |
| `render_map` | `map_id, out_path?, frame?, return_image?` | ruta PNG (+ bloque image base64 si `return_image`) |
| `build_tileset` | `tileset_id` | ruta .res |
| `build_map_scene` | `map_id` | ruta .tscn |
| `build_character` | `name` | ruta .tres |
| `tile_catalog` | `tileset_id, sheet?, limit?` | catálogo semántico |
| `describe_tile` | `tileset_id, tile` | descripción en texto |
| `search_tiles` | `tileset_id, query, limit?` | hits con ref+descripción |
| `analyze_map` | `map_id, ascii?` | informe completo + ASCII |
| `generate_map` | `recipe` | Map id generado + render |
| `audit_assets` | `hash_duplicates?` | informe de purga |
| `build_bundle` | `out_dir?, maps?` | bundle optimizado |
| `verify_better_terrain` | `tileset_path` | verificación del plugin |
| `get_docs` | `name?` | esta documentación |

Recursos: `rpgmv2godot://docs/<id>` (los .md embebidos). Prompts:
`analyze-map` (guía para analizar un mapa), `draw-map` (guía para
componer recetas).

## Ejemplos

```bash
curl -X POST localhost:9877/mcp -H 'Content-Type: application/json' -d \
 '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}'

curl -X POST localhost:9877/mcp -H 'Content-Type: application/json' -d \
 '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"analyze_map","arguments":{"map_id":1}}}'

curl -X POST localhost:9877/mcp -H 'Content-Type: application/json' -d \
 '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"generate_map","arguments":{"recipe":{"name":"ai","width":12,"height":9,"tileset":2,"ops":[{"layer":0,"fill":"A2_00"}]}}}}'
```

Cliente Python típico (MCP): transport StreamableHttp a
`http://127.0.0.1:9877/mcp`; las tools anteriores se mapean 1:1.

## Implementación

`RPGMVHttpServer` (TCPServer + StreamPeerTCP): HTTP/1.1 con
Content-Length, keep-alive, callback handler. `RPGMVMCPServer`: capa
JSON-RPC + registro de tools + acceso al autoload `RPGMV2G`. Cero
dependencias externas — solo GDScript. Test de integración:
`tests/test_mcp.gd` (cliente HTTPClient real).
