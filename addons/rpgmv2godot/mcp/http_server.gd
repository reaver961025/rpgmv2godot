@tool
class_name RPGMVHttpServer
extends Node
## Minimal HTTP/1.1 server in pure GDScript (TCPServer + StreamPeerTCP),
## built to carry the MCP JSON-RPC endpoint of this addon.
##
## Features: request-line + header parsing, Content-Length bodies, request
## handler callback returning {status, headers, body}, keep-alive or
## close-per-response, 100 ms poll loop in _process. No TLS, no chunked
## encoding (MCP clients send Content-Length).

signal request_completed

var port: int = 9877
var bind_address: String = "127.0.0.1"
var handler: Callable = Callable()   # (method, path, headers: Dictionary, body: String) -> Dictionary
var running: bool = false
var requests_served: int = 0

var _server := TCPServer.new()
var _conns := {}   # StreamPeerTCP -> {buf: PackedByteArray, state: "headers"|"body"|"done"}


func start(p_port: int = -1) -> bool:
        if p_port >= 0:
                port = p_port
        var err := _server.listen(port, bind_address)
        if err != OK:
                push_warning("rpgmv2godot http: cannot listen on %s:%d (%d)" % [bind_address, port, err])
                return false
        running = true
        return true


func stop() -> void:
        running = false
        for peer in _conns:
                peer.disconnect_from_host()
        _conns.clear()
        _server.stop()


func _process(_delta: float) -> void:
        if not running:
                return
        while _server.is_connection_available():
                var peer := _server.take_connection()
                _conns[peer] = {"buf": PackedByteArray(), "state": "headers"}
        var dead: Array = []
        for peer: StreamPeerTCP in _conns:
                peer.poll()
                var status := peer.get_status()
                if status == StreamPeerTCP.STATUS_NONE or status == StreamPeerTCP.STATUS_ERROR:
                        dead.append(peer)
                        continue
                _drain(peer)
                if _conns.has(peer) and _try_dispatch(peer):
                        request_completed.emit()
        for peer in dead:
                _conns.erase(peer)


func _drain(peer: StreamPeerTCP) -> void:
        var avail: int = peer.get_available_bytes()
        while avail > 0:
                var data: Array = peer.get_partial_data(avail)
                if data[0] != OK:
                        return
                var bytes: PackedByteArray = data[1]
                if bytes.is_empty():
                        return
                _conns[peer]["buf"].append_array(bytes)
                avail = peer.get_available_bytes()


## Parse + dispatch one full request per connection state. Returns true when
## a request completed (so the caller can count it).
func _try_dispatch(peer: StreamPeerTCP) -> bool:
        var c: Dictionary = _conns.get(peer, {})
        if c.is_empty():
                return false
        var buf: PackedByteArray = c["buf"]
        if c["state"] == "headers":
                var sep := _find_separator(buf)
                if sep < 0:
                        return false
                var head_txt := buf.slice(0, sep).get_string_from_utf8()
                var body_start: int = sep + 4
                var headers := _parse_headers(head_txt)
                if headers.is_empty():
                        _close(peer)
                        return false
                var request_line: String = head_txt.substr(0, head_txt.find("\r\n"))
                var parts := request_line.split(" ")
                if parts.size() < 3:
                        _close(peer)
                        return false
                c["method"] = parts[0]
                c["path"] = parts[1]
                c["headers"] = headers
                c["content_length"] = int(headers.get("content-length", "0"))
                c["body_start"] = body_start
                c["state"] = "body"
        if c["state"] == "body":
                var needed: int = int(c["content_length"]) + int(c["body_start"])
                if buf.size() < needed:
                        return false
                var body := buf.slice(int(c["body_start"]), needed)
                c["state"] = "respond"
                c["body"] = body.get_string_from_utf8()
        if c["state"] != "respond":
                return false

        # ---- dispatch -----------------------------------------------------
        var response: Dictionary = {"status": 500, "body": "no handler"}
        if handler.is_valid():
                response = handler.call(c["method"], c["path"], c["headers"], c.get("body", ""))
        if response.is_empty():
                response = {"status": 500, "body": "empty handler response"}
        var keep_alive: bool = str(c["headers"].get("connection", "keep-alive")).to_lower() != "close"
        _write_response(peer, response, keep_alive)
        requests_served += 1
        if keep_alive:
                _conns[peer] = {"buf": PackedByteArray(), "state": "headers"}
        else:
                _close(peer)
        return true


func _write_response(peer: StreamPeerTCP, response: Dictionary, keep_alive: bool) -> void:
        var status: int = int(response.get("status", 200))
        var body: Variant = response.get("body", "")
        var body_bytes: PackedByteArray
        if body is PackedByteArray:
                body_bytes = body
        else:
                body_bytes = String(body).to_utf8_buffer()
        var headers: Dictionary = response.get("headers", {})
        var head := "HTTP/1.1 %d %s\r\n" % [status, _reason(status)]
        headers = headers.duplicate()
        headers["Content-Type"] = str(response.get("content_type", headers.get("Content-Type", "application/json")))
        headers["Content-Length"] = str(body_bytes.size())
        headers["Connection"] = "keep-alive" if keep_alive else "close"
        for key in headers:
                head += "%s: %s\r\n" % [key, headers[key]]
        head += "\r\n"
        peer.put_data(head.to_utf8_buffer())
        peer.put_data(body_bytes)


func _close(peer: StreamPeerTCP) -> void:
        peer.disconnect_from_host()
        _conns.erase(peer)


func _find_separator(buf: PackedByteArray) -> int:
        var n := buf.size() - 4
        var i := 0
        while i <= n:
                if buf[i] == 13 and buf[i + 1] == 10 and buf[i + 2] == 13 and buf[i + 3] == 10:
                        return i
                i += 1
        return -1


func _parse_headers(head_txt: String) -> Dictionary:
        var lines := head_txt.split("\r\n")
        if lines.is_empty():
                return {}
        var out := {}
        for i in range(1, lines.size()):
                var line: String = lines[i]
                var colon := line.find(":")
                if colon <= 0:
                        continue
                out[line.substr(0, colon).strip_edges().to_lower()] = line.substr(colon + 1).strip_edges()
        return out


func _reason(status: int) -> String:
        match status:
                200: return "OK"
                202: return "Accepted"
                404: return "Not Found"
                405: return "Method Not Allowed"
                400: return "Bad Request"
                500: return "Internal Server Error"
                501: return "Not Implemented"
        return "OK"
