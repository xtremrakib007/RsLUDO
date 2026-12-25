extends "res://tests/test_case.gd"
## Online matches: your colour sits at the bottom left, so your card and your dice
## are on your side of the screen, and a dice tap is never lost while the last move
## is still animating or while the dice is flying to you.

const SceneRouterScript := preload("res://scripts/autoload/scene_router.gd")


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
	return screen


func _close_online(screen: Node) -> void:
	screen.queue_free()
	await tree.process_frame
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
