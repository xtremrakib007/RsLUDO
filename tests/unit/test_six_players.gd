extends "res://tests/test_case.gd"
## Five and six players: the six-armed board, its longer track, and the screens that show it.

const SceneRouterScript := preload("res://scripts/autoload/scene_router.gd")
const ARMS := BoardLayout.SIX_ARMS
const HOME := 82


func _open(id: String) -> Control:
	var screen: Control = (load(SceneRouterScript.SCREENS[id]) as PackedScene).instantiate()
	tree.root.add_child(screen)
	screen.size = Vector2(720, 1600)
	return screen


func _close(screen: Node) -> void:
	screen.queue_free()
	await tree.process_frame
	AppState.match_config = null
	AppState.pending_play = {}


func _state(count: int) -> MatchState:
	return MatchState.create(MatchConfig.seats_for_count(count))


func test_the_number_of_players_picks_the_board() -> void:
	for count in [2, 3, 4]:
		assert_eq(BoardLayout.arms_for(count), 4)
		assert_eq(_state(count).finish_progress(), 56)
	for count in [5, 6]:
		assert_eq(BoardLayout.arms_for(count), ARMS)
		assert_eq(_state(count).finish_progress(), HOME)
	assert_eq(BoardLayout.track_length(ARMS), 78)
	assert_eq(BoardLayout.last_track_progress(ARMS), 76)
	# The four-armed numbers the rest of the game uses stay what they were.
	assert_eq(BoardLayout.finish_progress(4), BoardLayout.FINISH_PROGRESS)
	assert_eq(BoardLayout.last_track_progress(4), BoardLayout.LAST_TRACK_PROGRESS)
	assert_eq(BoardLayout.track_length(4), BoardLayout.TRACK_LENGTH)


func test_every_walk_goes_square_by_square() -> void:
	for seat in ARMS:
		for p in range(1, HOME):
			var step := SixBoardLayout.progress_point(seat, p - 1).distance_to(SixBoardLayout.progress_point(seat, p))
			assert_true(step > 0.9 and step < 1.5, "seat %d step %d is %f squares" % [seat, p, step])


func test_no_two_squares_share_a_place() -> void:
	var points: Array[Vector2] = []
	for i in BoardLayout.track_length(ARMS):
		points.append(SixBoardLayout.track_point(i))
	for seat in ARMS:
		for i in BoardLayout.HOME_COLUMN_LENGTH:
			points.append(SixBoardLayout.home_column_point(seat, i))
	assert_eq(points.size(), 6 * 18, "every arm is full")
	for i in points.size():
		assert_true(Rect2(Vector2.ZERO, SixBoardLayout.SIZE).has_point(points[i]), "on the board")
		for k in i:
			assert_true(points[i].distance_to(points[k]) > 0.99, "squares %d and %d" % [i, k])


func test_start_squares_are_beside_their_own_yard() -> void:
	for seat in ARMS:
		var nearest := -1
		for other in ARMS:
			if nearest < 0 or SixBoardLayout.yard_centre(other).distance_to(SixBoardLayout.progress_point(seat, 0)) < SixBoardLayout.yard_centre(nearest).distance_to(SixBoardLayout.progress_point(seat, 0)):
				nearest = other
		assert_eq(nearest, seat)


func test_rules_use_the_longer_track() -> void:
	var rules := LudoRulesConfig.new()
	var state := _state(6)
	state.set_pawn_progress(0, 0, 55)
	state.phase = MatchState.Phase.AWAITING_MOVE
	state.last_roll = 3
	var moves := LudoRules.legal_moves(state, rules, 3)
	assert_eq(moves.size(), 1)
	assert_eq(moves[0].to, 58, "56 is an ordinary square here")
	state.set_pawn_progress(0, 0, 80)
	assert_eq(LudoRules.legal_moves(state, rules, 3).size(), 0, "home needs the exact number")
	assert_eq(LudoRules.legal_moves(state, rules, 2)[0].to, HOME)


func test_capture_across_the_last_arm() -> void:
	var state := _state(6)
	state.set_pawn_progress(5, 0, 10)
	state.set_pawn_progress(0, 0, 73)
	state.phase = MatchState.Phase.AWAITING_MOVE
	state.last_roll = 2
	var events := LudoRules.apply_move(state, LudoRulesConfig.new(), LudoMove.new(0, 0, 73, 75))
	assert_eq(state.pawn_progress(5, 0), MatchState.IN_BASE)
	assert_true(events.any(func(e: GameEvent) -> bool: return e.type == GameEvent.Type.PAWN_CAPTURED))


func test_bots_play_whole_matches() -> void:
	for count in [5, 6]:
		var dice := Dice.new()
		var game := LocalMatch.new(MatchConfig.create(ClassicMode.ID, count, count - 1), dice)
		var steps := 0
		while game.state.phase != MatchState.Phase.GAME_OVER and steps < 20000:
			steps += 1
			if game.state.phase == MatchState.Phase.AWAITING_ROLL:
				game.roll()
			else:
				game.move(LudoBot.choose_move(game.state, game.rules, game.legal_moves()))
		assert_eq(game.state.phase, MatchState.Phase.GAME_OVER, "%d players finish" % count)
		assert_eq(game.ranking().size(), count)
		assert_eq(game.state.pawns_finished(game.ranking()[0]), 4)


func test_only_ludo_seats_five_and_six() -> void:
	assert_true(MatchConfig.create(ClassicMode.ID, 6) != null)
	assert_true(MatchConfig.create(ClassicMode.ID, 7) == null)
	assert_true(MatchConfig.create(SnakesLaddersMode.ID, 5) == null)
	assert_eq(PlayChoices.start_action(PlayChoices.ONLINE, PlayChoices.QUICK, 6, false).count, 6)
	assert_eq(PlayChoices.start_action(PlayChoices.OFFLINE, PlayChoices.SNAKE, 6, false).count, 4)
	assert_false(PlayChoices.team_allowed(PlayChoices.CLASSIC, 6))


func test_a_saved_six_player_match_continues() -> void:
	var config := MatchConfig.create(ClassicMode.ID, 6, 5)
	var game := LocalMatch.new(config)
	game.state.set_pawn_progress(5, 2, 79)
	game.state.set_pawn_progress(4, 0, HOME)
	var data: Dictionary = JSON.parse_string(JSON.stringify(MatchSave.capture(config, game.state)))
	assert_true(MatchSave.is_valid(data))
	var restored := MatchSave.restore_ludo_state(data, MatchSave.restore_config(data))
	assert_eq(restored.pawn_progress(5, 2), 79)
	assert_eq(restored.pawn_progress(4, 0), HOME)


func test_your_yard_is_at_the_bottom_and_pawns_stay_upright() -> void:
	var view := BoardView.for_count(6)
	assert_true(view is SixBoardView)
	assert_false(BoardView.for_count(4) is SixBoardView)
	tree.root.add_child(view)
	view.size = SixBoardLayout.SIZE * 30.0
	view.setup(MatchConfig.seats_for_count(6))
	for seat in ARMS:
		view.set_view_turns(view.turns_to_you(seat))
		var a := view.base_position(seat, 0)
		var b := view.base_position(seat, 1)
		assert_true(a.y > view.size.y * 0.7, "seat %d is at the bottom" % seat)
		assert_true(absf((a.x + b.x) * 0.5 - view.size.x * 0.5) < 0.5, "in the middle")
		assert_true(absf(a.y - b.y) < 0.5, "the pawns stand level")
	view.queue_free()


func test_the_board_screen_has_a_card_for_everyone() -> void:
	for count in [5, 6]:
		AppState.match_config = MatchConfig.create(ClassicMode.ID, count, count - 1)
		var screen := _open("game")
		await tree.process_frame
		await tree.process_frame
		var panels: Dictionary = screen.get("_panels")
		assert_eq(panels.size(), count)
		assert_eq((screen.get("_dice_slots") as Dictionary).size(), count)
		assert_true(screen.get("board") is SixBoardView)
		for seat in panels:
			var r: Rect2 = (panels[seat] as Control).get_global_rect()
			assert_true(r.position.x >= -1.0 and r.end.x <= 721.0, "card %d is on the screen: %s" % [seat, r])
		await _close(screen)


func test_snake_ludo_goes_back_to_four() -> void:
	AppState.pending_play = {"kind": PlayChoices.OFFLINE, "count": 6}
	var screen := _open("play")
	await tree.process_frame
	assert_eq(screen.get("count"), 6)
	screen.call("pick_variation", PlayChoices.SNAKE)
	assert_eq(screen.get("count"), 4)
	assert_false((screen.find_child("Count6", true, false) as Button).visible)
	screen.call("pick_count", 5)
	assert_eq(screen.get("count"), 4)
	await _close(screen)


func test_a_long_match_says_so() -> void:
	assert_true("long match" in PlayChoices.note(PlayChoices.ONLINE, PlayChoices.CLASSIC, 6))
	assert_true("QUICK" in PlayChoices.note(PlayChoices.ONLINE, PlayChoices.CLASSIC, 5))
	assert_false("QUICK" in PlayChoices.note(PlayChoices.OFFLINE, PlayChoices.CLASSIC, 6), "Quick is not offered on this phone")
	assert_eq(PlayChoices.note(PlayChoices.ONLINE, PlayChoices.CLASSIC, 4), PlayChoices.VARIATION_NOTES.classic)
	assert_eq(PlayChoices.note(PlayChoices.ONLINE, PlayChoices.QUICK, 6), PlayChoices.VARIATION_NOTES.quick)
