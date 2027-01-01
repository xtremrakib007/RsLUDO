extends Node
## End-to-end check of online play: several real copies of the app's online client
## (scripts/net/online_service.gd) talk to a running RsLUDO server over WebSockets.
##
##   RSLUDO_E2E_URL=ws://127.0.0.1:8787 godot --headless --path . res://tests/e2e/online_e2e.tscn
##
## Covers random matchmaking (2 and 4 players), Quick mode, a friends' room joined by code,
## Team Up with a friend (party code, search together against random players),
## an invite, a dropped connection that comes back mid-match, a lone search that
## bots fill after 20 seconds (then played to the end against the bot), and plays matches
## to the end. Exits 0 when everything passed, 1 otherwise. Needs a server started
## with RSLUDO_RATE_LIMITS=0, since every test player shares one address.
## With RSLUDO_E2E_OWN=1 and a server started with RSLUDO_MATCH_ROOMS=100 the same is played
## in matches on their own (docs/MATCH_ROOMS.md).

const ServiceScript := preload("res://scripts/net/online_service.gd")
const TIMEOUT_MS := 20000

var _url := ""
## Every match is expected to be on its own.
var _own := OS.get_environment("RSLUDO_E2E_OWN") == "1"
var _failures: Array[String] = []
var _inbox := {}


func _ready() -> void:
	await get_tree().process_frame
	SceneRouter.navigation_enabled = false
	OnlineService.set("_server_url", "")
	_url = OS.get_environment("RSLUDO_E2E_URL")
	if _url.is_empty():
		_url = "ws://127.0.0.1:8787"
	print("Online end-to-end tests against ", _url, ", matches on their own" if _own else "")
	await _run("random match, 2 players, played to the end", _quick_match.bind(2))
	await _run("random match, 4 players, played to the end", _quick_match.bind(4))
	await _run("Quick mode, 3 players: two pawns each, the first home wins", _quick_mode.bind(3))
	await _run("Snakes & Ladders, 3 players: rolling only, played to the end", _snakes)
	await _run("friends' room by code, with a dropped connection mid-match", _friends_room)
	await _run("Team Up: a partner joins by code, then the pair plays random players", _team_party)
	await _run("invite someone you played with", _invite)
	await _run("keep-alive gets an answer", _keep_alive)
	await _run("a lone random search gets a bot after 20 seconds and plays it to the end", _bot_fill)
	print("\n%s" % ("ALL PASSED" if _failures.is_empty() else "FAILED:\n  " + "\n  ".join(_failures)))
	get_tree().quit(0 if _failures.is_empty() else 1)


func _run(title: String, scenario: Callable) -> void:
	print("\n== ", title)
	var before := _failures.size()
	var started := Time.get_ticks_msec()
	await scenario.call()
	for child in get_children():
		child.disconnect_server()
		child.queue_free()
	await get_tree().process_frame
	print("  %s (%d ms)" % ["PASS" if _failures.size() == before else "FAIL", Time.get_ticks_msec() - started])


func _check(ok: bool, message: String) -> bool:
	if not ok:
		_failures.append(message)
		print("  FAIL  ", message)
	return ok


# --- clients -----------------------------------------------------------------

func _client(display_name: String) -> Node:
	var c: Node = ServiceScript.new()
	c.name = display_name.replace(" ", "_")
	add_child(c)
	# Each test player is a fresh guest, not whoever the shared profile file remembers.
	c.set("_reconnect_token", "")
	c.set("_session_token", "")
	c.set("_was_in_room", false)
	c.guest_chosen = true
	_inbox[c] = []
	c.message_received.connect(func(m: Dictionary) -> void: _inbox[c].append(m))
	c.connect_server(_url, display_name)
	return c


func _last(c: Node, kind: String) -> Dictionary:
	var box: Array = _inbox.get(c, [])
	for i in range(box.size() - 1, -1, -1):
		if str(box[i].get("type", "")) == kind:
			return box[i]
	return {}


func _count(c: Node, kind: String) -> int:
	return (_inbox.get(c, []) as Array).filter(func(m: Dictionary) -> bool: return str(m.get("type", "")) == kind).size()


func _wait(condition: Callable, what: String, timeout_ms: int = TIMEOUT_MS) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while not condition.call():
		if Time.get_ticks_msec() > deadline:
			return _check(false, "timed out waiting for " + what)
		await get_tree().process_frame
	return true


func _connected(clients: Array) -> bool:
	return await _wait(func() -> bool: return clients.all(func(c: Node) -> bool: return c.is_connected_to_server()), "every player to connect")


# --- playing -------------------------------------------------------------------

## Pawns the player to move may move with the last roll (the server's rules).
static func legal_pawns(state: Dictionary) -> Array[int]:
	var out: Array[int] = []
	var seat := int(state.seats[int(state.turn_index)])
	# Team Up: a player whose pawns are all home moves their partner's pawns.
	# (JSON numbers arrive as floats, so compare as ints.)
	var finished: Array = (state.finish_order as Array).map(func(v: Variant) -> int: return int(v))
	var forfeited: Array = (state.get("forfeited", []) as Array).map(func(v: Variant) -> int: return int(v))
	if bool(state.get("team", false)) and finished.has(seat) and not forfeited.has(seat):
		var own := seat
		for other in state.seats:
			if int(other) != own and int(state.teams[str(int(other))]) == int(state.teams[str(own)]):
				seat = int(other)
				break
	var progress: Array = state.progress[str(seat)]
	var roll := int(state.last_roll)
	for pawn in 4:
		var from := int(progress[pawn])
		var to := -2
		if from == -1:
			to = 0 if roll == 6 else -2
		elif from < 56 and from + roll <= 56:
			to = from + roll
		if to >= 0:
			out.append(pawn)
	return out


## Plays the running match: whoever's turn it is rolls, then moves a legal pawn.
## Stops at the end of the match or after `max_actions` (then returns false).
func _play(clients: Array, max_actions: int = 4000) -> bool:
	for step in max_actions:
		var room: Dictionary = clients[0].room_snapshot
		if str(room.get("status", "")) == "COMPLETED":
			return true
		var state: Dictionary = room.get("state", {}) if room.get("state") is Dictionary else {}
		if state.is_empty() or int(state.get("phase", 0)) == 2:
			if not await _wait(func() -> bool: return str(clients[0].room_snapshot.get("status", "")) == "COMPLETED", "the match result"):
				return false
			return true
		if not await _wait(func() -> bool: return clients.all(func(c: Node) -> bool: return c.is_match_connected()), "every player to be in the match"):
			return false
		var seat := int(state.seats[int(state.turn_index)])
		var actor: Node = null
		for c in clients:
			if c.local_seat == seat:
				actor = c
		var sequence := int(state.sequence)
		if actor == null and _is_bot_seat(room, seat):
			# Bots play themselves on the server: wait for their roll or move.
			if not await _wait(func() -> bool:
				var now: Dictionary = clients[0].room_snapshot
				return str(now.get("status", "")) == "COMPLETED" or (now.get("state") is Dictionary and int(now.state.sequence) > sequence), "the bot to play"):
				return false
			continue
		if not _check(actor != null, "a player sits at seat %d" % seat):
			return false
		if int(state.phase) == 0:
			actor.roll()
		else:
			var pawns := legal_pawns(state)
			if not _check(not pawns.is_empty(), "a legal move exists when a move is expected"):
				return false
			actor.move_pawn(pawns[randi() % pawns.size()])
		var moved := await _wait(func() -> bool:
			var now: Dictionary = clients[0].room_snapshot
			return str(now.get("status", "")) == "COMPLETED" or (now.get("state") is Dictionary and int(now.state.sequence) > sequence), "the server to apply a move")
		if not moved:
			return false
	return false


static func _is_bot_seat(room: Dictionary, seat: int) -> bool:
	for p in room.get("players", []):
		if p is Dictionary and int(p.get("seat", -1)) == seat:
			return bool(p.get("bot", false))
	return false


func _all_received(clients: Array, kind: String) -> bool:
	return await _wait(func() -> bool: return clients.all(func(c: Node) -> bool: return not _last(c, kind).is_empty()), "every player to get " + kind)


func _check_result(clients: Array, count: int) -> void:
	for c in clients:
		var done := _last(c, "MATCH_COMPLETED")
		if not _check(not done.is_empty(), "%s gets the match result" % c.name):
			continue
		var places: Array = (done.result.players as Array).map(func(p: Dictionary) -> int: return int(p.place))
		places.sort()
		var expected := range(1, count + 1)
		_check(places == expected, "%s sees every place decided %s" % [c.name, str(places)])


# --- scenarios ------------------------------------------------------------------

func _quick_match(count: int) -> void:
	var clients: Array = []
	for i in count:
		clients.append(_client("Quick %d-%d" % [count, i + 1]))
	if not await _connected(clients):
		return
	for c in clients:
		c.quick_match(count)
		await get_tree().process_frame
	if not await _all_received(clients, "MATCH_STARTED"):
		return
	var seats: Array = clients.map(func(c: Node) -> int: return c.local_seat)
	_check(not seats.has(-1) and seats.size() == count, "every player knows their colour %s" % str(seats))
	_check(await _play(clients), "the %d-player match finishes" % count)
	await _all_received(clients, "MATCH_COMPLETED")
	_check_result(clients, count)


## Quick mode: two pawns each start on the board, and the match ends with the first player home.
func _quick_mode(count: int) -> void:
	var clients: Array = []
	for i in count:
		clients.append(_client("Fast %d-%d" % [count, i + 1]))
	if not await _connected(clients):
		return
	for c in clients:
		c.quick_match(count, false, true)
		await get_tree().process_frame
	if not await _all_received(clients, "MATCH_STARTED"):
		return
	var room: Dictionary = clients[0].room_snapshot
	_check(bool(room.get("quick_game", false)), "the room is a Quick mode room")
	var state: Dictionary = room.get("state", {}) if room.get("state") is Dictionary else {}
	var pawns: Array = (state.get("progress", {}) as Dictionary).get(str(clients[0].local_seat), [])
	_check(pawns.map(func(v: Variant) -> int: return int(v)) == [0, 0, 56, 56], "two pawns start on the board %s" % str(pawns))
	_check(await _play(clients), "the Quick mode match finishes")
	await _all_received(clients, "MATCH_COMPLETED")
	var final: Dictionary = clients[0].room_snapshot.get("state", {}) if clients[0].room_snapshot.get("state") is Dictionary else {}
	_check((final.get("finish_order", []) as Array).size() == 1, "the match ends with the first player home")
	_check_result(clients, count)


func _bot_fill() -> void:
	var me: Node = _client("Lonely")
	if not await _connected([me]):
		return
	me.quick_match(2)
	if not await _wait(func() -> bool: return not _last(me, "MATCH_STARTED").is_empty(), "bots to fill the search", 35000):
		return
	var room: Dictionary = _last(me, "MATCH_STARTED").room
	var bots := (room.players as Array).filter(func(p: Variant) -> bool: return p is Dictionary and bool(p.get("bot", false)))
	_check(bots.size() == 1, "one bot took the empty seat")
	if not bots.is_empty():
		_check(str(bots[0].display_name).ends_with("(Bot)"), "the bot's name says it is a bot")
	_check(me.local_seat >= 0, "the player knows their colour")
	# A full match against a bot takes minutes (the bot waits for each animation), so
	# play a stretch of it, check the bot played its own turns, then leave.
	await _play([me], 24)
	var bot_seat := -1 if bots.is_empty() else int(bots[0].seat)
	var bot_turns := (_inbox[me] as Array).filter(func(m: Dictionary) -> bool:
		if str(m.get("type", "")) != "MATCH_EVENT" or bool(m.get("auto", false)):
			return false
		return (m.get("events", []) as Array).any(func(e: Variant) -> bool: return e is Dictionary and str(e.get("type", "")) == "ROLLED" and int(e.get("seat", -1)) == bot_seat)).size()
	_check(bot_turns >= 3, "the bot rolled by itself (%d times)" % bot_turns)
	var timed_out := (_inbox[me] as Array).filter(func(m: Dictionary) -> bool: return str(m.get("type", "")) == "MATCH_EVENT" and bool(m.get("auto", false)) and int(m.get("auto_seat", -1)) == bot_seat).size()
	_check(timed_out == 0, "the timer never played for the bot")
	if str(me.room_snapshot.get("status", "")) != "COMPLETED":
		me.leave_room()
	if not await _all_received([me], "MATCH_COMPLETED"):
		return
	_check_result([me], 2)
	var result: Dictionary = _last(me, "MATCH_COMPLETED").get("result", {})
	_check(bool(result.get("bots", false)), "the result says bots played")


func _friends_room() -> void:
	var host := _client("Host")
	var friend := _client("Friend")
	if not await _connected([host, friend]):
		return
	host.create_room(2)
	if not await _wait(func() -> bool: return not _last(host, "ROOM_CREATED").is_empty(), "the room to be created"):
		return
	var code := str(_last(host, "ROOM_CREATED").room.code)
	_check(code.length() == 8, "the room has an 8-character code")
	friend.join_room(code.to_lower())
	if not await _wait(func() -> bool: return (host.room_snapshot.get("players", []) as Array).all(func(p: Variant) -> bool: return p != null), "the friend to join by code"):
		return
	friend.set_ready(true)
	await _wait(func() -> bool: return (host.room_snapshot.get("players", []) as Array).all(func(p: Variant) -> bool: return p != null and bool(p.ready)), "both players to be ready")
	host.start_match()
	if not await _all_received([host, friend], "MATCH_STARTED"):
		return
	# A few turns, then the friend's connection drops without warning.
	await _play([host, friend], 12)
	var link: MatchLink = friend.get("_link")
	_check((link != null) == _own, "the match is played where the server was told to")
	if link != null:
		# Without the main server nobody notices anything; then the match's connection goes too.
		friend.call("_drop_socket")
		_check(await _wait(func() -> bool: return not friend.is_connected_to_server(), "the main server's connection to drop"), "the main server is gone")
		await _play([host, friend], 6)
		_check(friend.is_match_connected(), "the match went on without the main server")
		link.call("_lost")
	var welcomes := _count(friend, "WELCOME")
	friend.call("_drop_socket")
	_check(await _wait(func() -> bool: return friend.seat_kept_ms_left() > 0, "the friend's app to say the seat is kept"), "the dropped player sees how long the seat is kept")
	if not await _wait(func() -> bool: return _count(friend, "WELCOME") > welcomes and friend.is_connected_to_server(), "the friend to reconnect by itself"):
		return
	await _wait(func() -> bool: return friend.is_match_connected(), "the friend to be back in the match")
	_check(friend.seat_kept_ms_left() == -1, "back online: no countdown")
	var saw_away := false
	for m in _inbox[host]:
		if str(m.get("type", "")) != "ROOM_SNAPSHOT" or not m.get("room") is Dictionary:
			continue
		for p in m.room.get("players", []):
			if p is Dictionary and str(p.get("player_id", "")) == friend.player_id and not bool(p.get("connected", true)) and int(p.get("away_ms_left", 0)) > 0:
				saw_away = true
	_check(saw_away, "the host saw the friend reconnecting, with the time their seat is kept")
	await _wait(func() -> bool: return _count(friend, "RESYNC") > 0 and str(friend.room_snapshot.get("status", "")) in ["PLAYING", "COMPLETED"], "the friend's match to come back")
	_check(friend.active_match or str(friend.room_snapshot.get("status", "")) == "COMPLETED", "the friend is back in the match")
	_check(await _play([host, friend]), "the friends' match finishes after the reconnect")
	await _all_received([host, friend], "MATCH_COMPLETED")
	_check_result([host, friend], 2)


func _team_party() -> void:
	var leader := _client("Party Lead")
	var friend := _client("Party Friend")
	var solos := [_client("Solo A"), _client("Solo B")]
	if not await _connected([leader, friend] + solos):
		return
	leader.create_party()
	if not await _wait(func() -> bool: return not _last(leader, "ROOM_CREATED").is_empty(), "the team code"):
		return
	friend.join_room(str(_last(leader, "ROOM_CREATED").room.code))
	var pair_here := func() -> bool: return (leader.room_snapshot.get("players", []) as Array).filter(func(p: Variant) -> bool: return p != null).size() == 2
	if not await _wait(pair_here, "the partner to join by code"):
		return
	_check(bool(friend.room_snapshot.get("party_lobby", false)), "the partner sees the party")
	# Search, stop, and search again.
	friend.party_search()
	if not await _wait(func() -> bool: return bool(leader.room_snapshot.get("quick", false)), "the pair's search to start"):
		return
	leader.party_cancel()
	if not await _wait(func() -> bool: return not _last(friend, "PARTY_UPDATE").is_empty(), "the search to stop for both"):
		return
	leader.party_search()
	if not await _wait(func() -> bool: return bool(friend.room_snapshot.get("quick", false)), "the pair to search again"):
		return
	for c in solos:
		c.quick_match(4, true)
		await get_tree().process_frame
	var everyone: Array = [leader, friend] + solos
	if not await _all_received(everyone, "MATCH_STARTED"):
		return
	_check(leader.local_seat % 2 == friend.local_seat % 2, "the friends are partners (seats %d and %d)" % [leader.local_seat, friend.local_seat])
	_check(solos[0].local_seat % 2 == solos[1].local_seat % 2 and solos[0].local_seat % 2 != leader.local_seat % 2, "the random players are the other team")
	_check(await _play(everyone), "the Team Up match finishes")
	await _all_received(everyone, "MATCH_COMPLETED")
	var result: Dictionary = _last(leader, "MATCH_COMPLETED").get("result", {})
	var won := func(c: Node) -> bool:
		for p in result.get("players", []):
			if str(p.player_id) == str(c.player_id):
				return bool(p.get("won", false))
		return false
	_check(bool(result.get("team", false)), "the result is a team result")
	_check(won.call(leader) == won.call(friend) and won.call(leader) != won.call(solos[0]), "the friends win or lose together")


func _snakes() -> void:
	var clients: Array = []
	for i in 3:
		clients.append(_client("Climber %d" % i))
	if not await _connected(clients):
		return
	for c in clients:
		c.quick_match(3, false, false, false, 0, true)
		await get_tree().process_frame
	if not await _all_received(clients, "MATCH_STARTED"):
		return
	var room: Dictionary = _last(clients[0], "MATCH_STARTED").get("room", {})
	_check(bool(room.get("snakes_game", false)), "the room plays Snakes & Ladders")
	_check(not str(room.state.board.title).is_empty() and not (room.state.board.snakes as Dictionary).is_empty(), "the state brings its board")
	_check(await _play(clients), "the Snakes & Ladders match finishes")
	await _all_received(clients, "MATCH_COMPLETED")
	_check(_last(clients[0], "MATCH_COMPLETED").get("result", {}).get("mode", "") == "snakes_ladders", "the result says which game it was")


func _invite() -> void:
	var host := _client("Inviter")
	var guest := _client("Invitee")
	if not await _connected([host, guest]):
		return
	# Strangers are not listed: a first match, which one of them leaves at once, makes them known.
	host.quick_match(2)
	guest.quick_match(2)
	if not await _all_received([host, guest], "MATCH_STARTED"):
		return
	guest.leave_room()
	if not await _wait(func() -> bool: return not _last(host, "MATCH_COMPLETED").is_empty(), "the first match to end"):
		return
	host.leave_room()
	_inbox[host].clear()
	_inbox[guest].clear()
	await _wait(func() -> bool: return host.room_snapshot.is_empty() and guest.room_snapshot.is_empty(), "both to be out of the first room")
	host.create_room(2)
	if not await _wait(func() -> bool: return not _last(host, "ROOM_CREATED").is_empty(), "the room to be created"):
		return
	var target := str(guest.player_id)
	var listed := func() -> bool:
		if Engine.get_process_frames() % 30 == 0:
			host.request_online_players()
		return (host.online_players as Array).any(func(p: Variant) -> bool: return p is Dictionary and str(p.get("player_id", "")) == target)
	await _wait(listed, "the invitee to show as online")
	host.invite_player(target)
	if not await _wait(func() -> bool: return not guest.pending_invite.is_empty(), "the invite to arrive"):
		return
	guest.accept_invite()
	if not await _wait(func() -> bool: return (host.room_snapshot.get("players", []) as Array).all(func(p: Variant) -> bool: return p != null), "the invitee to join"):
		return
	guest.set_ready(true)
	await _wait(func() -> bool: return (host.room_snapshot.get("players", []) as Array).all(func(p: Variant) -> bool: return p != null and bool(p.ready)), "both players to be ready")
	host.start_match()
	if not await _all_received([host, guest], "MATCH_STARTED"):
		return
	host.leave_room()
	if await _wait(func() -> bool: return not _last(guest, "MATCH_COMPLETED").is_empty(), "the match to end when the inviter leaves"):
		var result: Dictionary = _last(guest, "MATCH_COMPLETED").result
		var me: Array = (result.players as Array).filter(func(p: Dictionary) -> bool: return str(p.player_id) == target)
		_check(not me.is_empty() and int(me[0].place) == 1, "the player who stayed wins")


func _keep_alive() -> void:
	var c := _client("Pinger")
	if not await _connected([c]):
		return
	var before := int(c.get("_last_rx_ms"))
	c.set("_next_ping_ms", 0)
	_check(await _wait(func() -> bool: return int(c.get("_last_rx_ms")) > before, "an answer to the keep-alive", 5000), "the server answers keep-alives")
