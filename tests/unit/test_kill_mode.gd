extends "res://tests/test_case.gd"
## 1 Kill Win: one pawn each starts out and the first capture wins, offline and online.

const SceneRouterScript := preload("res://scripts/autoload/scene_router.gd")
const OnlineScreenScript := preload("res://scripts/ui/screens/online_screen.gd")
const OnlineServiceScript := preload("res://scripts/net/online_service.gd")


func _match(count: int) -> LocalMatch:
	var config := MatchConfig.create(ClassicMode.ID, count)
	config.rules.first_capture_wins = true
	return LocalMatch.new(config, Dice.new(3))


func test_one_pawn_each_starts_on_the_board() -> void:
	var m := _match(3)
	for seat in m.state.seats:
		assert_eq(m.state.progress[seat], [0, -1, -1, -1])


func test_first_capture_wins_the_match() -> void:
	var m := _match(4)
	m.state.set_pawn_progress(0, 0, 2)
	m.state.set_pawn_progress(1, 0, 30)
	m.state.set_pawn_progress(2, 0, 32)
	m.state.set_pawn_progress(3, 0, 40)
	m.state.phase = MatchState.Phase.AWAITING_MOVE
	m.state.last_roll = 4
	var events := m.move(m.legal_moves()[0])
	assert_eq(events.map(func(e: GameEvent) -> int: return e.type), [GameEvent.Type.PAWN_MOVED, GameEvent.Type.PAWN_CAPTURED, GameEvent.Type.GAME_OVER])
	assert_eq(events[2].data["ranking"], [0, 3, 1, 2] as Array[int], "same places as the server gives")
	assert_eq(m.state.phase, MatchState.Phase.GAME_OVER)


func test_classic_still_plays_on_after_a_capture() -> void:
	var m := LocalMatch.new(MatchConfig.create(ClassicMode.ID, 2))
	m.state.set_pawn_progress(0, 0, 2)
	m.state.set_pawn_progress(2, 0, 32)
	m.state.phase = MatchState.Phase.AWAITING_MOVE
	m.state.last_roll = 4
	m.move(m.legal_moves()[0])
	assert_eq(m.state.phase, MatchState.Phase.AWAITING_ROLL)


func test_bots_always_finish_a_match() -> void:
	for start in 12:
		var m := _match(4)
		m.dice = Dice.new(start + 1)
		var steps := 0
		while m.state.phase != MatchState.Phase.GAME_OVER and steps < 5000:
			steps += 1
			if m.state.phase == MatchState.Phase.AWAITING_ROLL:
				m.roll()
			else:
				m.move(LudoBot.choose_move(m.state, m.rules, m.legal_moves()))
		assert_eq(m.state.phase, MatchState.Phase.GAME_OVER, "match %d ends" % start)


func test_bot_takes_the_winning_capture() -> void:
	var m := _match(2)
	m.state.progress[0] = [2, 52, -1, -1]
	m.state.set_pawn_progress(2, 0, 32)
	m.state.phase = MatchState.Phase.AWAITING_MOVE
	m.state.last_roll = 4
	assert_eq(LudoBot.choose_move(m.state, m.rules, m.legal_moves()).pawn, 0, "even over bringing a pawn home")


func test_a_saved_match_keeps_the_game() -> void:
	var m := _match(2)
	var data: Dictionary = JSON.parse_string(JSON.stringify(MatchSave.capture(m.config, m.state)))
	var config := MatchSave.restore_config(data)
	assert_true(config.rules.first_capture_wins)
	assert_eq(MatchSave.describe(data), "1 Kill Win - 2 players")
	assert_eq(config.game_title(), "1 Kill Win")
	assert_eq(PlayChoices.offline_setup(config).variation, "kill", "Back from the lobby keeps it picked")


func test_choices_and_messages() -> void:
	assert_eq(PlayChoices.start_action(PlayChoices.ONLINE, "kill", 4, true), {"kind": "quick", "count": 4, "team": false, "quick_game": false, "kill_game": true})
	assert_eq(PlayChoices.start_action(PlayChoices.OFFLINE, "kill", 2, false), {"kind": "offline", "mode": ClassicMode.ID, "count": 2, "team": false, "kill_game": true})
	assert_eq(OnlineScreenScript.next_action("3", "kill"), {"kind": "quick", "count": 3, "team": false, "kill_game": true})
	assert_eq(OnlineServiceScript._room_request("QUICK_MATCH", 2, false, false, true), {"type": "QUICK_MATCH", "player_count": 2, "team": false, "kill_game": true})
	assert_eq(OnlineServiceScript._room_request("CREATE_ROOM", 4, true, false, true), {"type": "CREATE_ROOM", "player_count": 4, "team": true})
	assert_eq(OnlineScreenScript.game_line({"player_count": 2, "players": [], "kill_game": true}), "2 players  •  1 Kill Win")


func test_online_screen_offers_it() -> void:
	var screen: Node = load(SceneRouterScript.SCREENS["online"]).instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	(screen.get("_game_buttons")["kill"] as Button).pressed.emit()
	assert_eq(OnlineService.picked_game, "kill")
	assert_eq((screen.get("_player_tiles")["2"].find_child("Subtitle", true, false) as Label).text, "1 Kill Win")
	screen.queue_free()
	await tree.process_frame
	OnlineService.picked_game = "classic"


func test_start_on_this_phone_sets_the_rule() -> void:
	AppState.pending_play = {"kind": PlayChoices.OFFLINE, "count": 2, "variation": "kill"}
	var screen: Node = load(SceneRouterScript.SCREENS["play"]).instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	screen.call("start")
	assert_eq(SceneRouter.last_requested, "lobby")
	assert_true(AppState.match_config.rules.first_capture_wins)
	screen.queue_free()
	await tree.process_frame
	AppState.pending_play = {}
	AppState.match_config = null


func test_online_match_uses_the_rule_from_the_room() -> void:
	var old_id := OnlineService.player_id
	OnlineService.player_id = "me"
	var players := [{"player_id": "me", "display_name": "Me", "seat": 0}, {"player_id": "b", "display_name": "Bo", "seat": 2}]
	assert_true(OnlineService.enter_match({"player_count": 2, "players": players, "kill_game": true}))
	assert_true(AppState.match_config.rules.first_capture_wins)
	assert_true(OnlineService.enter_match({"player_count": 2, "players": players}))
	assert_false(AppState.match_config.rules.first_capture_wins, "the next Classic match is Classic again")
	OnlineService.player_id = old_id
	OnlineService.active_match = false
	OnlineService.local_seat = -1
	OnlineService.room_snapshot = {}
	OnlineService.call("_set_in_room", false)
	AppState.match_config = null
