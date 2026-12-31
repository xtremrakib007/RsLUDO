extends "res://tests/test_case.gd"
## Online matches: your colour sits at the bottom left, so your card and your dice
## are on your side of the screen, and a dice tap is never lost while the last move
## is still animating or while the dice is flying to you.

const SceneRouterScript := preload("res://scripts/autoload/scene_router.gd")


## What the app sent to the (pretend) server.
var sent: Array[Dictionary] = []


func _base_centre(seat: int) -> Vector2:
	var base := BoardLayout.base_rect(seat)
	return Vector2(base.position) + Vector2(base.size) * 0.5


func test_board_turns_each_colour_to_the_bottom_left() -> void:
	var half := BoardLayout.GRID_SIZE * 0.5
	for seat in 4:
		var turns := BoardView.turns_to_bottom_left(seat)
		var centre := BoardView.turned_point(_base_centre(seat), turns)
		assert_true(centre.x < half and centre.y > half, "seat %d's home ends up bottom left, got %s" % [seat, centre])
	# Turning keeps every square on the board and four turns change nothing.
	var point := Vector2(2.5, 6.5)
	assert_eq(BoardView.turned_point(point, 4), point, "four quarter turns is no turn")
	var turned := BoardView.turned_point(point, 1)
	assert_true(turned.x >= 0.0 and turned.y >= 0.0 and turned.x <= BoardLayout.GRID_SIZE and turned.y <= BoardLayout.GRID_SIZE, "turned point stays on the board")


func test_turned_board_draws_bases_where_pawns_stand() -> void:
	var board := BoardView.new()
	board.size = Vector2(600, 600)
	tree.root.add_child(board)
	await tree.process_frame
	board.set_view_turns(BoardView.turns_to_bottom_left(0))
	var pawn: Node2D = board.pawn_node(0, 0)
	assert_true(pawn.position.x < 300.0 and pawn.position.y > 300.0, "red pawns sit in the bottom-left base, got %s" % pawn.position)
	var cell := board.cell_rect(Vector2i(0, 0))
	assert_true(is_equal_approx(cell.size.x, board.cell_size()) and is_equal_approx(cell.size.y, board.cell_size()), "a turned square keeps its size")
	board.queue_free()
	await tree.process_frame


func _open_online(local_index: int, phase: int = 0) -> Node:
	AppState.match_config = MatchConfig.create(ClassicMode.ID, 2)
	var seats: Array = MatchConfig.seats_for_count(2)
	var progress := {}
	for seat in seats:
		progress[str(seat)] = [-1, -1, -1, -1]
	OnlineService.active_match = true
	OnlineService.local_seat = int(seats[local_index])
	OnlineService.room_snapshot = {
		"status": "PLAYING", "player_count": 2, "turn_ms_left": 10000, "turn_timeout_ms": 10000,
		"state": {"seats": seats, "progress": progress, "turn_index": local_index, "phase": phase, "last_roll": 6 if phase == 1 else 0, "consecutive_sixes": 0, "finish_order": [], "forfeited": [], "sequence": 0},
	}
	var screen: Node = load(SceneRouterScript.SCREENS["game"]).instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	await tree.process_frame
	sent.clear()
	OnlineService.send_hook = func(message: Dictionary) -> void: sent.append(message)
	return screen


func _close_online(screen: Node) -> void:
	screen.queue_free()
	await tree.process_frame
	OnlineService.send_hook = Callable()
	OnlineService.set("_pending", {})
	OnlineService.call("_set_in_room", false)
	OnlineService.active_match = false
	OnlineService.local_seat = -1
	OnlineService.room_snapshot = {}
	AppState.match_config = MatchConfig.create(ClassicMode.ID, 4)


func test_your_card_and_dice_are_at_the_bottom_left_online() -> void:
	for local_index in 2:
		var screen := await _open_online(local_index)
		var me := OnlineService.local_seat
		assert_eq(screen.call("_seat_at_corner", 3), me, "your colour is in the bottom-left corner")
		var board: Control = screen.get("board")
		var middle := board.get_global_rect().get_center()
		var card: Control = (screen.get("_panels") as Dictionary).get(me)
		assert_true(card != null and card.get_global_rect().get_center().y > middle.y, "your card is below the board")
		var slot: Control = (screen.get("_dice_slots") as Dictionary).get(me)
		assert_true(slot != null and slot.get_global_rect().get_center().y > middle.y, "your dice spot is below the board")
		var pawn: Node2D = board.call("pawn_node", me, 0)
		var pawn_global: Vector2 = board.get_global_transform() * pawn.position
		assert_true(pawn_global.x < middle.x and pawn_global.y > middle.y, "your pawns are in the bottom-left base")
		await _close_online(screen)


func test_offline_board_is_not_turned() -> void:
	AppState.match_config = MatchConfig.create(ClassicMode.ID, 4)
	AppState.resume_match = {}
	var screen: Node = load(SceneRouterScript.SCREENS["game"]).instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	assert_eq(screen.get("_view_turns"), 0, "pass and play keeps the usual board")
	assert_eq(screen.call("_seat_at_corner", 0), 0, "red stays top left offline")
	screen.queue_free()
	await tree.process_frame


func test_dice_tap_during_the_last_animation_is_kept() -> void:
	var screen := await _open_online(0)
	screen.set("_busy", true)
	screen.call("_on_dice_pressed")
	assert_true(screen.get("_roll_wanted"), "a tap while the last move animates is remembered")
	screen.set("_busy", false)
	screen.call("_after_events")
	assert_false(screen.get("_roll_wanted"), "the remembered tap is used")
	assert_true(screen.get("_busy"), "the roll was sent as soon as the animation ended")
	await _close_online(screen)


func test_kept_tap_is_dropped_when_the_turn_moves_on() -> void:
	var screen := await _open_online(0)
	screen.set("_busy", true)
	screen.call("_on_dice_pressed")
	# The timer rolled first: now it is time to choose a pawn.
	var state: MatchState = screen.get("local_match").state
	state.phase = MatchState.Phase.AWAITING_MOVE
	state.last_roll = 3
	screen.set("_busy", false)
	screen.call("_after_events")
	assert_false(screen.get("_roll_wanted"), "an old tap never rolls a later turn")
	await _close_online(screen)


func test_tap_on_your_dice_spot_rolls_even_while_the_dice_flies_in() -> void:
	var screen := await _open_online(0)
	var me := OnlineService.local_seat
	var slots: Dictionary = screen.get("_dice_slots")
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	var other := -1
	for seat in slots:
		if seat != me and (slots[seat] as Control).mouse_filter == Control.MOUSE_FILTER_STOP:
			other = seat
	if other >= 0:
		(slots[other] as Control).gui_input.emit(press)
		assert_false(screen.get("_busy"), "a tap on the other player's spot does not roll")
	screen.set("_dice_moving", true)
	(slots[me] as Control).gui_input.emit(press)
	assert_true(screen.get("_busy"), "a tap on your own spot rolls the dice")
	await _close_online(screen)


# --- The dice answers your tap at once, and waits for the server's roll ------

func _sent(kind: String) -> Array:
	return sent.filter(func(m: Dictionary) -> bool: return m.type == kind)


## The room after `changes` to the match state.
func _room_with(changes: Dictionary) -> Dictionary:
	var room: Dictionary = OnlineService.room_snapshot.duplicate(true)
	(room.state as Dictionary).merge(changes, true)
	return room


func _rolled(id: String, value: int, sequence: int = 1) -> Dictionary:
	var me := OnlineService.local_seat
	return {"type": "MATCH_EVENT", "sequence": sequence, "action_id": id, "events": [{"type": "ROLLED", "seat": me, "value": value}, {"type": "NO_MOVES", "seat": me}],
		"room": _room_with({"sequence": sequence, "turn_index": 1, "last_roll": value})}


func _until(condition: Callable, frames: int = 600) -> bool:
	for i in frames:
		if condition.call():
			return true
		await tree.process_frame
	return false


func test_dice_tumbles_from_the_tap_and_lands_on_the_servers_number() -> void:
	var screen := await _open_online(0)
	var dice: Dice3DView = screen.get("_dice")
	var before := dice.value
	screen.call("_on_dice_pressed")
	assert_true(dice.is_waiting(), "the dice tumbles in the same frame as the tap")
	assert_eq(_sent("ROLL_REQUEST").size(), 1, "one roll went out")
	for i in 4:
		screen.call("_on_dice_pressed")
		await tree.process_frame
	assert_eq(_sent("ROLL_REQUEST").size(), 1, "more taps never send another roll")
	assert_eq(dice.value, before, "no number is shown before the server has rolled")
	OnlineService.call("_handle", _rolled(sent[0].action_id, 3))
	assert_false(OnlineService.action_pending(), "answered")
	assert_false(dice.is_waiting(), "the same tumble goes on into the landing")
	assert_true(await _until(func() -> bool: return not screen.get("_draining")), "the roll was played")
	assert_eq(dice.value, 3, "it lands on the server's number")
	assert_eq(dice.top_face(), 3, "and shows it on top")
	assert_false(screen.get("_roll_wanted"), "the extra taps do not roll a later turn")
	OnlineService.call("_handle", _rolled(sent[0].action_id, 5))
	await tree.process_frame
	assert_eq(dice.value, 3, "the same answer a second time changes nothing")
	await _close_online(screen)


func test_roll_without_an_answer_is_sent_again_with_the_same_id() -> void:
	var screen := await _open_online(0)
	screen.call("_on_dice_pressed")
	var start := Time.get_ticks_msec()
	OnlineService.call("_poll_action", start + 1000)
	assert_eq(_sent("ROLL_REQUEST").size(), 1, "not yet")
	OnlineService.call("_poll_action", start + 3100)
	var rolls := _sent("ROLL_REQUEST")
	assert_eq(rolls.size(), 2, "sent again")
	assert_eq(rolls[1].action_id, rolls[0].action_id, "as the same roll")
	assert_eq(rolls[1].sequence, 0, "only good for this step")
	assert_false(OnlineService.roll(), "a new roll has to wait")
	# After the last try it asks how the match stands, and only then may you roll again.
	OnlineService.call("_poll_action", start + 6300)
	OnlineService.call("_poll_action", start + 9500)
	assert_eq(_sent("ROLL_REQUEST").size(), 3, "three tries")
	assert_eq(_sent("RESYNC_REQUEST").size(), 1, "then the state of the match")
	assert_true(screen.get("_busy"))
	OnlineService.call("_handle", {"type": "RESYNC", "room": _room_with({})})
	assert_false(screen.get("_busy"), "ready for a new tap")
	assert_false((screen.get("_dice") as Dice3DView).is_waiting(), "and the dice is put down")
	await _close_online(screen)


func test_roll_survives_a_lost_connection() -> void:
	var screen := await _open_online(0)
	screen.call("_on_dice_pressed")
	var hook := OnlineService.send_hook
	OnlineService.send_hook = Callable()
	OnlineService.call("_poll_action", Time.get_ticks_msec())
	screen.call("_on_online_connection", false, "Connection lost.")
	await tree.process_frame
	assert_false((screen.get("_dice") as Dice3DView).is_waiting(), "no dice tumbling without a connection")
	assert_true(OnlineService.action_pending(), "the roll is not forgotten")
	OnlineService.send_hook = hook
	OnlineService.call("_handle", {"type": "RESYNC", "room": _room_with({})})
	assert_eq(_sent("ROLL_REQUEST").size(), 2, "sent again once back, because the match still waits for it")
	assert_eq(sent[0].action_id, _sent("ROLL_REQUEST")[1].action_id)
	assert_true(screen.get("_busy"), "still waiting")
	# This time the server had rolled before the connection went.
	OnlineService.get("_pending").resend = true
	OnlineService.call("_handle", {"type": "RESYNC", "room": _room_with({"sequence": 1, "phase": 1, "last_roll": 6})})
	assert_eq(_sent("ROLL_REQUEST").size(), 2, "not sent a third time")
	assert_false(OnlineService.action_pending())
	assert_true(await _until(func() -> bool: return _sent("MOVE_REQUEST").size() == 1), "the match goes on: a six with every pawn at home moves by itself")
	await _close_online(screen)


func test_tap_without_a_connection_says_so() -> void:
	var screen := await _open_online(0)
	OnlineService.send_hook = Callable()
	screen.call("_on_dice_pressed")
	assert_false((screen.get("_dice") as Dice3DView).is_waiting(), "the dice does not pretend to roll")
	assert_false(screen.get("_busy"), "you can tap again")
	assert_false(OnlineService.action_pending(), "and nothing is sent later by surprise")
	await _close_online(screen)


func test_refused_roll_puts_the_dice_down() -> void:
	var screen := await _open_online(0)
	var dice: Dice3DView = screen.get("_dice")
	screen.call("_on_dice_pressed")
	OnlineService.call("_handle", {"type": "ERROR", "reason": "NOT_FOUND", "request": "FRIEND_REQUEST"})
	assert_true(dice.is_waiting() and screen.get("_busy"), "an error about something else does not end the roll")
	OnlineService.call("_handle", {"type": "ERROR", "reason": "RATE_LIMITED", "request": "ROLL_REQUEST"})
	assert_false(dice.is_waiting() or screen.get("_busy"), "ready for another tap")
	# The timer was faster: catch up with the match first.
	screen.call("_on_dice_pressed")
	sent.clear()
	OnlineService.call("_handle", {"type": "ERROR", "reason": "NOT_YOUR_TURN", "request": "ROLL_REQUEST", "action_id": OnlineService.get("_pending").id})
	assert_eq(sent, [{"type": "RESYNC_REQUEST"}] as Array[Dictionary])
	await _close_online(screen)


func test_a_player_leaving_does_not_answer_your_roll() -> void:
	var screen := await _open_online(0)
	screen.call("_on_dice_pressed")
	OnlineService.call("_handle", {"type": "MATCH_EVENT", "sequence": 1, "events": [{"type": "PLAYER_FORFEITED", "seat": 1}], "room": _room_with({"sequence": 1})})
	assert_true(OnlineService.action_pending(), "still waiting")
	assert_true(await _until(func() -> bool: return not screen.get("_draining")))
	assert_true(screen.get("_busy"), "no second roll")
	OnlineService.call("_handle", _rolled(sent[0].action_id, 2, 2))
	assert_true(await _until(func() -> bool: return not screen.get("_draining")))
	assert_eq((screen.get("_dice") as Dice3DView).value, 2)
	await _close_online(screen)


func test_after_a_server_restart_the_match_goes_on_from_its_last_save() -> void:
	var screen := await _open_online(0)
	screen.set("_last_sequence", 9)
	OnlineService.call("_handle", {"type": "RESYNC", "room": _room_with({"sequence": 7})})
	assert_eq(screen.get("_last_sequence"), 7, "steps 8 and 9 will come again")
	await _close_online(screen)


func test_instant_dice_can_be_switched_off() -> void:
	var before := LiveSettings.settings
	LiveSettings.settings = {"off": ["instant_dice"]}
	var screen := await _open_online(0)
	screen.call("_on_dice_pressed")
	assert_false((screen.get("_dice") as Dice3DView).is_waiting(), "as before: it moves when the answer comes")
	assert_eq(_sent("ROLL_REQUEST").size(), 1, "the roll is sent all the same")
	LiveSettings.settings = before
	await _close_online(screen)


func test_answers_time_goes_with_the_next_roll() -> void:
	var screen := await _open_online(0)
	assert_true(OnlineService.roll())
	OnlineService.call("_handle", _rolled(sent[0].action_id, 3))
	assert_true(await _until(func() -> bool: return not screen.get("_draining")))
	sent.clear()
	assert_true(OnlineService.roll())
	assert_true(sent[0].has("last_ms") and int(sent[0].last_ms) >= 0, "for the server's speed count")
	assert_false((OnlineService.get("_pending").message as Dictionary).has("last_ms"), "counted once, not with every try")
	await _close_online(screen)
