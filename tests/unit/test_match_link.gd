extends "res://tests/test_case.gd"
## A match on its own (docs/MATCH_ROOMS.md): which connection a message takes, and whom the
## board listens to. The connections themselves are tested in tests/e2e with a real server.

const ServiceScript := preload("res://scripts/net/online_service.gd")
const ID := "11111111-2222-3333-4444-555555555555"


## Takes what is sent to the match instead of a network.
class FakeLink extends MatchLink:
	var sent: Array = []
	func send(message: Dictionary) -> bool:
		sent.append(message)
		return connected
	func poll(_now: int) -> void:
		pass


var _heard: Array = []


func _room(status: String = "PLAYING", sequence: int = 3, id: String = ID) -> Dictionary:
	return {"match_id": id, "status": status, "player_count": 2, "players": [], "state": {"sequence": sequence, "seats": [0, 2]}}


## An online service in a match on its own, with a link that only notes what it is given.
func _service() -> Node:
	var s: Node = ServiceScript.new()
	s.active_match = true
	s.room_snapshot = _room()
	var closing: Array[WebSocketPeer] = []
	var link := FakeLink.new(closing)
	link.match_id = ID
	link.connected = true
	link.changed.connect(s._on_link_changed)
	link.message_received.connect(s._on_link_message)
	s._link = link
	_heard = []
	s.message_received.connect(func(m: Dictionary) -> void: _heard.append(str(m.type)))
	return s


func test_address_and_waits() -> void:
	assert_eq(MatchLink.url_for("wss://play.example.com", ID), "wss://play.example.com/match/" + ID)
	assert_eq(MatchLink.url_for("ws://127.0.0.1:8787/", ID), "ws://127.0.0.1:8787/match/" + ID)
	assert_eq(range(1, 7).map(MatchLink.retry_delay_ms), [500, 1000, 2000, 4000, 5000, 5000])


func test_rolls_chat_and_voice_go_to_the_match() -> void:
	var s := _service()
	assert_true(s.is_match_connected(), "without the main server the match goes on")
	assert_true(s.roll(), "a roll goes out")
	for kind in ["CHAT_SEND", "VOICE_DATA", "RESYNC_REQUEST"]:
		s.send_request({"type": kind})
	assert_eq(s._link.sent.map(func(m: Dictionary) -> String: return m.type), ["ROLL_REQUEST", "CHAT_SEND", "VOICE_DATA", "RESYNC_REQUEST"])
	var link: FakeLink = s._link
	s.forfeit()
	assert_eq(link.sent.back().type, "FORFEIT", "the match hears of it too")
	assert_true(s._link == null, "and is left")
	s.free()


func test_the_main_server_does_not_disturb_the_board() -> void:
	var s := _service()
	s.roll()
	s._handle({"type": "ROOM_SNAPSHOT", "room": {"match_id": ID, "status": "PLAYING", "state": null}})
	assert_eq(s.room_snapshot.state.sequence, 3, "its room has no board")
	s._handle({"type": "ERROR", "request": "ROLL_REQUEST", "reason": "X"})
	assert_true(s.action_pending(), "it does not answer rolls")
	s._handle({"type": "PRESENCE", "online_count": 7})
	assert_eq(s.online_count, 7, "everything else counts")
	assert_eq(_heard, ["ERROR", "PRESENCE"])
	s._on_link_message({"type": "MATCH_EVENT", "action_id": s._pending.id, "events": [], "sequence": 4, "room": _room("PLAYING", 4)})
	assert_false(s.action_pending(), "the match does")
	assert_eq(s.room_snapshot.state.sequence, 4)
	s.free()


func test_the_end_comes_from_the_match_and_only_once() -> void:
	var s := _service()
	var result := {"match_id": ID, "players": [], "entry": 0}
	# The main server is quicker: its word waits a moment.
	s._handle({"type": "MATCH_COMPLETED", "result": result, "room": _room("COMPLETED", 9)})
	assert_eq(_heard, [])
	s._on_link_message({"type": "MATCH_EVENT", "events": [], "sequence": 9, "room": _room("PLAYING", 9)})
	s._on_link_message({"type": "MATCH_COMPLETED", "result": result, "room": _room("COMPLETED", 9)})
	assert_eq(_heard, ["MATCH_EVENT", "MATCH_COMPLETED"])
	assert_true(s._link == null, "nothing more to hear there")
	assert_false(s.active_match)
	# Once more, and a "your match is there" from before it was counted.
	s._handle({"type": "MATCH_COMPLETED", "result": result, "room": _room("COMPLETED", 9)})
	s._handle({"type": "RESYNC", "own": {"match_id": ID, "ticket": "t"}, "room": _room()})
	assert_eq(_heard.size(), 2)
	assert_true(s._link == null)
	s.free()


func test_the_main_server_ends_it_when_the_match_cannot() -> void:
	var s := _service()
	var over := {"type": "MATCH_COMPLETED", "result": {"match_id": ID}, "room": _room("COMPLETED", 9)}
	s._handle(over)
	s._late_end_ms -= 5000
	s._poll_link(Time.get_ticks_msec())
	assert_eq(_heard, ["MATCH_COMPLETED"], "after a moment")
	s.free()
	s = _service()
	s._link.connected = false
	s._handle(over)
	assert_eq(_heard, ["MATCH_COMPLETED"], "at once while that connection is down")
	assert_true(s._link == null)
	s.free()


func test_losing_one_connection_leaves_the_other() -> void:
	var s := _service()
	var notes: Array = []
	s.match_connection_changed.connect(func(on: bool, _d: String) -> void: notes.append(on))
	s._say_connection(false, "gone")
	assert_eq(notes, [], "the board does not care about the main server")
	assert_eq(s.seat_kept_ms_left(), -1)
	s._link.last_rx_ms = Time.get_ticks_msec()
	s._link.connected = false
	s._link.changed.emit(false, "gone")
	assert_eq(notes, [false])
	assert_true(s.seat_kept_ms_left() > 80000, "but the seat's time runs when the match is gone")
	# The main server is back and knows of no match, and neither connection has one.
	s._handle({"type": "WELCOME", "in_room": false, "player_id": "p"})
	assert_false(s.active_match)
	assert_true(s._link == null)
	s.free()


func test_back_at_the_main_server_during_the_match() -> void:
	var s := _service()
	s._handle({"type": "WELCOME", "in_room": false, "player_id": "p"})
	assert_true(s.active_match, "the match itself knows better")
	s._handle({"type": "RESYNC", "own": {"match_id": ID, "ticket": "new"}, "room": _room()})
	assert_eq(s._link.ticket, "new")
	assert_false("RESYNC" in _heard)
	s._handle({"type": "ROOM_CLOSED", "reason": "MATCH_LOST"})
	assert_true(s._link == null)
	s.free()
