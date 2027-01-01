class_name MatchLink
extends RefCounted
## The app's second connection: to one match that is played on its own (docs/MATCH_ROOMS.md).
## It gets in with the ticket the main server gave it, keeps trying while the match is on,
## and never asks the main server on the way. OnlineService opens and polls it.

signal message_received(message: Dictionary)
signal changed(connected: bool, detail: String)

const MAX_RETRY_DELAY_MS := 5000
const CONNECT_TIMEOUT_MS := 10000
const WELCOME_TIMEOUT_MS := 8000
const HEARTBEAT_MS := 20000
const SILENCE_LIMIT_MS := 50000
## The ticket was refused: the main server is asked for a new one meanwhile.
const REFUSED_WAIT_MS := 10000

var match_id := ""
var ticket := ""
## In the match: it knows who we are and answers.
var connected := false
var last_rx_ms := 0

var _url := ""
var _socket: WebSocketPeer = null
var _hello_sent := false
var _started_ms := 0
var _next_ping_ms := 0
var _retry_at_ms := -1
var _attempt := 0
var _closed := false
## Sockets that still have to finish closing; whoever owns this list polls them.
var _closing: Array[WebSocketPeer]


func _init(closing: Array[WebSocketPeer]) -> void:
	_closing = closing


## "wss://host/any" and a match id -> "wss://host/match/<id>".
static func url_for(server: String, id: String) -> String:
	var host := server.find("://") + 3
	var path := server.find("/", host)
	return (server if path < 0 else server.left(path)) + "/match/" + id


func open(server: String, id: String, seat_ticket: String) -> void:
	match_id = id
	ticket = seat_ticket
	_url = url_for(server, id)
	_connect()


## Stops for good; nothing is heard from it afterwards.
func close() -> void:
	_closed = true
	connected = false
	_retry_at_ms = -1
	_drop()


func send(message: Dictionary) -> bool:
	return connected and _socket != null and _socket.send_text(JSON.stringify(message)) == OK


## Back from the background: try again at once, or make sure the connection still answers.
func check_now() -> void:
	var now := Time.get_ticks_msec()
	if _retry_at_ms >= 0:
		_retry_at_ms = now
	elif connected:
		_next_ping_ms = 0
		last_rx_ms = mini(last_rx_ms, now - SILENCE_LIMIT_MS + 8000)


func poll(now: int) -> void:
	if _retry_at_ms >= 0 and now >= _retry_at_ms:
		_connect()
	if _socket == null:
		return
	_socket.poll()
	match _socket.get_ready_state():
		WebSocketPeer.STATE_CONNECTING:
			if now - _started_ms > CONNECT_TIMEOUT_MS:
				_lost()
		WebSocketPeer.STATE_OPEN:
			_poll_open(now)
		WebSocketPeer.STATE_CLOSED:
			_lost()


func _connect() -> void:
	_drop()
	_retry_at_ms = -1
	_hello_sent = false
	_started_ms = Time.get_ticks_msec()
	_socket = WebSocketPeer.new()
	if _socket.connect_to_url(_url) != OK:
		_lost()


func _poll_open(now: int) -> void:
	if not _hello_sent:
		_hello_sent = true
		last_rx_ms = now
		_next_ping_ms = now + HEARTBEAT_MS
		_socket.send_text(JSON.stringify({"type": "HELLO", "six_arms": true, "snakes_ladders": true, "match_rooms": true, "reconnect_token": ticket}))
	var socket := _socket
	# What a message sets off may close this connection.
	while socket == _socket and socket.get_available_packet_count() > 0:
		last_rx_ms = Time.get_ticks_msec()
		var parsed: Variant = JSON.parse_string(socket.get_packet().get_string_from_utf8())
		if parsed is Dictionary:
			_take(parsed)
	if socket != _socket:
		return
	now = Time.get_ticks_msec()
	if (not connected and now - _started_ms > CONNECT_TIMEOUT_MS + WELCOME_TIMEOUT_MS) or now - last_rx_ms > SILENCE_LIMIT_MS:
		_lost()
	elif now >= _next_ping_ms:
		_next_ping_ms = now + HEARTBEAT_MS
		_socket.send_text(JSON.stringify({"type": "PING"}))


func _take(message: Dictionary) -> void:
	match str(message.get("type", "")):
		"PONG":
			return
		"WELCOME":
			connected = true
			_attempt = 0
			changed.emit(true, "")
		"ERROR":
			if str(message.get("reason", "")) == "TICKET_INVALID":
				_lost()
				_retry_at_ms = Time.get_ticks_msec() + REFUSED_WAIT_MS
	message_received.emit(message)


## The connection is gone or never came: try again soon, a little different on every phone.
func _lost() -> void:
	_drop()
	if _closed:
		return
	connected = false
	_attempt += 1
	_retry_at_ms = Time.get_ticks_msec() + int(retry_delay_ms(_attempt) * randf_range(0.6, 1.4))
	changed.emit(false, "Connection lost. Reconnecting (attempt %d)..." % _attempt)


## 0.5 s, 1 s, 2 s, 4 s, 5 s: shorter than for the main server, a turn is waiting.
static func retry_delay_ms(attempt: int) -> int:
	return mini(500 * (1 << clampi(attempt - 1, 0, 10)), MAX_RETRY_DELAY_MS)


func _drop() -> void:
	if _socket != null and _socket.get_ready_state() != WebSocketPeer.STATE_CLOSED:
		_socket.close()
		_closing.append(_socket)
	_socket = null
