extends "res://tests/test_case.gd"
## Online Snakes & Ladders: picking it, and the match screen that plays the server's events.

const SceneRouterScript := preload("res://scripts/autoload/scene_router.gd")
const OnlineScreenScript := preload("res://scripts/ui/screens/online_screen.gd")
const OnlineServiceScript := preload("res://scripts/net/online_service.gd")


func _room(positions: Dictionary, extra: Dictionary = {}) -> Dictionary:
	var state := {
		"seats": [0, 2], "positions": positions, "snakes_game": true, "turn_index": 0, "phase": 0, "last_roll": 0,
		"consecutive_sixes": 0, "finish_order": [], "forfeited": [], "sequence": 0,
		"board": {"id": "long_snakes", "title": "Long Snakes", "ladders": {"6": 27}, "snakes": {"34": 12}},
	}
	state.merge(extra, true)
	return {
		"status": "PLAYING", "player_count": 2, "snakes_game": true, "turn_ms_left": 10000, "turn_timeout_ms": 10000, "state": state,
		"players": [
			{"seat": 0, "player_id": "me", "display_name": "Me", "connected": true, "forfeited": false},
			{"seat": 2, "player_id": "p2", "display_name": "Ben", "connected": true, "forfeited": false},
		],
	}


func test_picking_snakes_online() -> void:
	assert_eq(PlayChoices.start_action(PlayChoices.ONLINE, PlayChoices.SNAKE, 3, true, 100), {"kind": "quick", "count": 3, "team": false, "quick_game": false, "snakes_game": true, "entry": 100})
	assert_eq(PlayChoices.start_action(PlayChoices.FRIENDS, PlayChoices.SNAKE, 6, false).count, 4, "four players at most")
	assert_eq(OnlineScreenScript.next_action("2", "snakes_ladders"), {"kind": "quick", "count": 2, "team": false, "snakes_game": true})
	assert_eq(OnlineServiceScript._room_request("QUICK_MATCH", 4, true, false, false, true), {"type": "QUICK_MATCH", "player_count": 4, "team": false, "snakes_game": true})
	assert_eq(OnlineScreenScript.game_line({"player_count": 2, "players": [], "snakes_game": true}), "2 players  •  Snake Ludo")


func test_the_hub_shows_only_what_snakes_can_play() -> void:
	var before := OnlineService.picked_game
	var screen: Node = load(SceneRouterScript.SCREENS["online"]).instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	var tiles: Dictionary = screen.get("_player_tiles")
	screen.call("_select_game", "snakes_ladders")
	assert_eq(["2", "3", "4", "5", "6"].filter(func(id: String) -> bool: return (tiles[id] as Control).visible), ["2", "3", "4"])
	assert_false((tiles["team_up"] as Control).is_visible_in_tree(), "no Team Up")
	screen.call("_select_game", "classic")
	assert_true((tiles["6"] as Control).visible and (tiles["team_up"] as Control).is_visible_in_tree(), "back for Ludo")
	screen.queue_free()
	await tree.process_frame
	OnlineService.picked_game = before


func test_an_online_match_follows_the_server() -> void:
	var saved_id := OnlineService.player_id
	OnlineService.player_id = "me"
	assert_true(OnlineService.enter_match(_room({"0": 0, "2": 5})))
	assert_eq(SceneRouter.last_requested, "snl_online_game")
	assert_eq(AppState.match_config.mode_id, SnakesLaddersMode.ID, "counts as Snakes & Ladders in the rewards")
	var screen: Node = load(SceneRouterScript.SCREENS["snl_online_game"]).instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	await tree.process_frame
	var view: SnlBoardView = screen.get("snl_board")
	assert_eq(view.board.title, "Long Snakes", "the server's board")
	assert_eq(view.board.destination(34), 12)
	assert_eq(view.pawn_count(), 2)
	assert_eq(str((screen.get("_status_labels")[2] as Label).text), "Square 5")
	assert_true(screen.get("chat") != null, "with chat and voice")
	screen.call("_on_online_message", {"type": "MATCH_EVENT", "sequence": 1, "room": _room({"0": 27, "2": 5}, {"turn_index": 1, "sequence": 1, "last_roll": 6}), "events": [
		{"type": "ROLLED", "seat": 0, "value": 6}, {"type": "PAWN_MOVED", "seat": 0, "pawn": 0, "from": 0, "to": 6}, {"type": "LADDER_CLIMB", "seat": 0, "from": 6, "to": 27}]})
	for i in 1200:
		if not bool(screen.get("_draining")):
			break
		await tree.process_frame
	assert_false(bool(screen.get("_draining")), "the events were shown")
	assert_eq((screen.get("squares") as SnlState).position_of(0), 27)
	assert_true(view.pawn_node(0).position.distance_to(view.square_center(27)) < view.cell_size() * 0.5, "the pawn stands at the ladder's top")
	assert_true(str((screen.get("_hint_label") as Label).text).contains("Ben"), "Ben's turn")
	screen.queue_free()
	await tree.process_frame
	OnlineService.active_match = false
	OnlineService.local_seat = -1
	OnlineService.room_snapshot = {}
	OnlineService.player_id = saved_id
	OnlineService.call("_set_in_room", false)
	AppState.match_config = MatchConfig.create(ClassicMode.ID, 4)
