extends Node
signal connection_changed(connected: bool, detail: String)
signal message_received(message: Dictionary)
const PROFILE_PATH := "user://online_profile.cfg"
var _socket := WebSocketPeer.new()
var _server_url := ""
var _display_name := "Guest"
var _reconnect_token := ""
var _hello_sent := false
var _connected_once := false
var player_id := ""
var local_seat := -1
var active_match := false
var room_snapshot: Dictionary = {}

func _ready() -> void:
	_load_profile()

func _process(_delta: float) -> void:
	if _socket.get_ready_state() == WebSocketPeer.STATE_CLOSED: return
	_socket.poll()
	var state := _socket.get_ready_state()
	if state == WebSocketPeer.STATE_OPEN and not _hello_sent:
		_hello_sent = true
		_send({"type":"HELLO","display_name":_display_name,"reconnect_token":_reconnect_token})
	if state == WebSocketPeer.STATE_OPEN:
		while _socket.get_available_packet_count() > 0:
			var packet := _socket.get_packet()
			var parsed: Variant = JSON.parse_string(packet.get_string_from_utf8())
			if parsed is Dictionary:
				if parsed.get("room") is Dictionary:
					room_snapshot = parsed.room
				if parsed.get("type","") == "MATCH_STARTED": active_match = true
				if parsed.get("type","") == "RESYNC" and room_snapshot.get("status","") == "PLAYING": active_match = true
				if parsed.get("type","") == "MATCH_COMPLETED": active_match = false
				if parsed.get("type","") == "WELCOME":
					_reconnect_token = str(parsed.get("reconnect_token",""))
					player_id = str(parsed.get("player_id",""))
					_save_profile()
					_connected_once = true
					connection_changed.emit(true,"Connected to RsLUDO online.")
				message_received.emit(parsed)
	elif state == WebSocketPeer.STATE_CLOSED and _connected_once:
		_connected_once = false
		connection_changed.emit(false,"Connection closed. Reconnect to continue.")

func connect_server(url: String, display_name: String) -> Error:
	var clean := url.strip_edges()
	if not (clean.begins_with("ws://") or clean.begins_with("wss://")): return ERR_INVALID_PARAMETER
	if _socket.get_ready_state() != WebSocketPeer.STATE_CLOSED: _socket.close()
	_socket = WebSocketPeer.new()
	_server_url = clean
	_display_name = display_name.strip_edges().substr(0,18)
	if _display_name.is_empty(): _display_name = "Guest"
	_hello_sent = false
	_connected_once = false
	return _socket.connect_to_url(_server_url)

func reconnect_server() -> Error:\n\tif _server_url.is_empty():\n\t\treturn ERR_UNCONFIGURED\n\treturn connect_server(_server_url, _display_name)\n\nfunc disconnect_server() -> void:
	active_match = false
	local_seat = -1
	room_snapshot = {}
	if _socket.get_ready_state() != WebSocketPeer.STATE_CLOSED: _socket.close()
	_hello_sent = false
	_connected_once = false

func is_connected_to_server() -> bool:
	return _socket.get_ready_state() == WebSocketPeer.STATE_OPEN and _hello_sent


## True only after a live WebSocket connection is established.
func is_available() -> bool:
	return is_connected_to_server()

func create_room(player_count: int) -> void: _send({"type":"CREATE_ROOM","player_count":player_count})
func join_room(room_code: String) -> void: _send({"type":"JOIN_ROOM","code":room_code.strip_edges().to_upper()})
func quick_match(player_count: int) -> void: _send({"type":"QUICK_MATCH","player_count":player_count})
func set_ready(ready: bool) -> void: _send({"type":"SET_READY","ready":ready})
func start_match() -> void: _send({"type":"START_MATCH"})
func request_resync() -> void: _send({"type":"RESYNC_REQUEST"})
func roll() -> void: _send({"type":"ROLL_REQUEST","action_id":Crypto.new().generate_random_bytes(16).hex_encode()})
func move_pawn(pawn_index: int) -> void: _send({"type":"MOVE_REQUEST","action_id":Crypto.new().generate_random_bytes(16).hex_encode(),"pawn_index":pawn_index})
func leave_room() -> void: _send({"type":"LEAVE_ROOM"})

func _send(message: Dictionary) -> void:
	if _socket.get_ready_state() != WebSocketPeer.STATE_OPEN:
		connection_changed.emit(false,"Connect to the online server first.")
		return
	_socket.send_text(JSON.stringify(message))

func _load_profile() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(PROFILE_PATH) == OK: _reconnect_token = str(cfg.get_value("online","reconnect_token",""))

func _save_profile() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("online","reconnect_token",_reconnect_token)
	cfg.save(PROFILE_PATH)
