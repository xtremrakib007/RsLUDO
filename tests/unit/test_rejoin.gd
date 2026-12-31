extends "res://tests/test_case.gd"
## Rejoin after a dropped connection: the others see who is reconnecting and for how
## long the seat is kept, and the player who dropped sees the same while reconnecting.

const SceneRouterScript := preload("res://scripts/autoload/scene_router.gd")


func _room(seats: Array, local_index: int, other: Dictionary) -> Dictionary:
	var progress := {}
	for seat in seats:
		progress[str(seat)] = [-1, -1, -1, -1]
	var players := []
	for i in seats.size():
		var data := {"seat": int(seats[i]), "player_id": "p%d" % i, "display_name": "P%d" % i, "connected": true, "forfeited": false}
		if i != local_index:
			data.merge(other, true)
		players.append(data)
	return {
		"status": "PLAYING", "player_count": seats.size(), "turn_ms_left": 10000, "turn_timeout_ms": 10000, "players": players,
		"state": {"seats": seats, "progress": progress, "turn_index": 0, "phase": 0, "last_roll": 0, "consecutive_sixes": 0, "finish_order": [], "forfeited": [], "sequence": 0},
	}


func _open(local_index: int) -> Node:
	AppState.match_config = MatchConfig.create(ClassicMode.ID, 2)
	var seats: Array = MatchConfig.seats_for_count(2)
	OnlineService.active_match = true
	OnlineService.local_seat = int(seats[local_index])
	OnlineService.room_snapshot = _room(seats, local_index, {})
	var screen: Node = load(SceneRouterScript.SCREENS["game"]).instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	await tree.process_frame
	return screen


func _close(screen: Node) -> void:
	screen.queue_free()
	await tree.process_frame
	OnlineService.active_match = false
	OnlineService.local_seat = -1
	OnlineService.room_snapshot = {}
	OnlineService.set("_offline_since_ms", -1)
	AppState.match_config = MatchConfig.create(ClassicMode.ID, 4)


func test_others_see_who_is_reconnecting_and_when_they_are_back() -> void:
	var screen := await _open(0)
	var seats: Array = MatchConfig.seats_for_count(2)
	var other := int(seats[1])
	OnlineService.message_received.emit({"type": "ROOM_SNAPSHOT", "room": _room(seats, 0, {"connected": false, "away_ms_left": 60000})})
	await tree.process_frame
	assert_eq(screen.away_seconds_left(other), 60, "the seat countdown starts from the server's time")
	var label: Label = screen.get("_status_labels")[other]
	assert_eq(label.text, "Reconnecting... 60s", "the player's card says they are reconnecting")
	OnlineService.message_received.emit({"type": "ROOM_SNAPSHOT", "room": _room(seats, 0, {})})
	await tree.process_frame
	assert_eq(screen.away_seconds_left(other), 0, "back: no countdown")
	assert_eq(label.text, "Home 0/4", "the card shows the race again")
	await _close(screen)


func test_your_own_line_shows_how_long_the_seat_is_kept() -> void:
	var game_script: GDScript = load("res://scripts/ui/screens/game_screen.gd")
	assert_eq(game_script.offline_text(74200), "Connection lost. Reconnecting... your seat is kept for 75s")
	assert_eq(game_script.offline_text(0), "Connection lost. Still trying to reconnect...")
	var screen := await _open(0)
	OnlineService.rejoin_grace_ms = 90000
	# The clock counts from the start of this run, which can be only seconds ago.
	var away := mini(30000, Time.get_ticks_msec())
	OnlineService.set("_offline_since_ms", Time.get_ticks_msec() - away)
	var left := OnlineService.seat_kept_ms_left()
	assert_true(left > 89000 - away and left <= 90000 - away, "%d ms offline are taken off the 90 seconds, got %d" % [away, left])
	await tree.process_frame
	assert_true(str(screen.get("_timer_label").text).begins_with("Connection lost. Reconnecting"), "the turn line says the seat is kept")
	await _close(screen)
	assert_eq(OnlineService.seat_kept_ms_left(), -1, "nothing to show outside a match")


func _welcome(extra: Dictionary) -> void:
	var message := {"type": "WELCOME", "in_room": true}
	message.merge(extra, true)
	OnlineService.message_received.emit(message)


func test_a_match_that_ended_without_you_does_not_leave_a_dead_board() -> void:
	var nav := SceneRouter.navigation_enabled
	SceneRouter.navigation_enabled = false
	for signed_out: bool in [false, true]:
		var screen := await _open(0)
		_welcome({"restarted": true})
		assert_false(screen.has_node("MatchGone"), "still in the match: play on")
		_welcome({"in_room": false, "auth_error": "SESSION_EXPIRED" if signed_out else null})
		_welcome({"in_room": false})
		await tree.process_frame
		assert_true(screen.has_node("MatchGone"), "told what happened")
		var button := screen.find_child("MatchGoneOk", true, false) as Button
		assert_eq(button.text, "SIGN IN" if signed_out else "OK", "and what to do")
		assert_true(screen.get("_busy"), "nothing to tap on the old board")
		await _close(screen)
	SceneRouter.navigation_enabled = nav


func test_phones_do_not_all_come_back_in_the_same_moment() -> void:
	var waits := {}
	for i in 50:
		var wait: int = OnlineService.call("_retry_wait_ms", 1)
		assert_true(wait >= 600 and wait <= 1400, "about a second, got %d" % wait)
		waits[wait] = true
	assert_true(waits.size() > 10, "spread out")
