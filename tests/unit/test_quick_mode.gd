extends "res://tests/test_case.gd"
## Online Quick mode: 2 pawns each, both start on the board, first player home wins.
## The server plays the rules; the app picks the mode, sends it, and shows only the
## two pawns in play.

const SceneRouterScript := preload("res://scripts/autoload/scene_router.gd")
const OnlineScreenScript := preload("res://scripts/ui/screens/online_screen.gd")
const GameScreenScript := preload("res://scripts/ui/screens/game_screen.gd")
const OnlineServiceScript := preload("res://scripts/net/online_service.gd")


func test_next_and_rooms_ask_the_server_for_quick_mode() -> void:
	assert_eq(OnlineScreenScript.next_action("3", "quick"), {"kind": "quick", "count": 3, "team": false, "quick_game": true})
	assert_eq(OnlineScreenScript.next_action("4", "quick"), {"kind": "quick", "count": 4, "team": false, "quick_game": true})
	assert_eq(OnlineScreenScript.next_action("2", "classic"), {"kind": "quick", "count": 2, "team": false}, "Classic sends no Quick flag")


func test_messages_never_mix_quick_mode_and_team_up() -> void:
	assert_eq(OnlineServiceScript._room_request("QUICK_MATCH", 2, false, true), {"type": "QUICK_MATCH", "player_count": 2, "team": false, "quick_game": true})
	assert_eq(OnlineServiceScript._room_request("CREATE_ROOM", 4, false, false), {"type": "CREATE_ROOM", "player_count": 4, "team": false})
	assert_eq(OnlineServiceScript._room_request("QUICK_MATCH", 4, true, true), {"type": "QUICK_MATCH", "player_count": 4, "team": true})


func test_match_state_counts_only_pawns_in_play() -> void:
	var state := MatchState.create([0, 2] as Array[int])
	state.pawns_in_play = 2
	state.progress[0] = [56, 30, 56, 56]
	assert_eq(state.pawns_finished(0), 1, "pawns sitting out are not counted as brought home")
	assert_false(state.has_finished(0))
	state.progress[0] = [56, 56, 56, 56]
	assert_true(state.has_finished(0))


func test_quick_match_shows_only_two_pawns_each() -> void:
	AppState.match_config = MatchConfig.create(ClassicMode.ID, 2)
	var seats: Array = MatchConfig.seats_for_count(2)
	var progress := {}
	for seat in seats:
		progress[str(seat)] = [0, 0, 56, 56]
	OnlineService.active_match = true
	OnlineService.local_seat = int(seats[0])
	OnlineService.room_snapshot = {
		"status": "PLAYING", "player_count": 2, "quick_game": true, "turn_ms_left": 10000, "turn_timeout_ms": 10000,
		"state": {"seats": seats, "progress": progress, "turn_index": 0, "phase": 0, "last_roll": 0, "consecutive_sixes": 0, "finish_order": [], "forfeited": [], "sequence": 0, "quick_game": true, "pawns_in_play": 2},
	}
	var screen: Node = load(SceneRouterScript.SCREENS["game"]).instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	await tree.process_frame
	var state: MatchState = (screen.get("local_match") as LocalMatch).state
	assert_eq(state.pawns_in_play, 2)
	assert_eq(state.pawns_finished(int(seats[0])), 0)
	var board: BoardView = screen.get("board")
	for seat in seats:
		assert_true(board.pawn_node(int(seat), 0).visible, "pawn 1 is in play")
		assert_true(board.pawn_node(int(seat), 1).visible, "pawn 2 is in play")
		assert_false(board.pawn_node(int(seat), 2).visible, "pawn 3 sits out")
		assert_false(board.pawn_node(int(seat), 3).visible, "pawn 4 sits out")
	assert_eq(GameScreenScript.quick_mode_intro(2), "Quick: 2 pawns each. First to bring them home wins!")
	screen.queue_free()
	await tree.process_frame
	OnlineService.active_match = false
	OnlineService.local_seat = -1
	OnlineService.room_snapshot = {}
	AppState.match_config = MatchConfig.create(ClassicMode.ID, 4)


func test_classic_match_still_shows_four_pawns() -> void:
	var board := BoardView.new()
	board.size = Vector2(600, 600)
	board.setup([0, 2] as Array[int])
	tree.root.add_child(board)
	await tree.process_frame
	board.sync(MatchState.create([0, 2] as Array[int]))
	for pawn in 4:
		assert_true(board.pawn_node(0, pawn).visible)
	board.queue_free()
	await tree.process_frame
