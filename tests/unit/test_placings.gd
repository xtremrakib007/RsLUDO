extends "res://tests/test_case.gd"
## The match goes on after the winner until 1st, 2nd and 3rd are decided, and the
## places show on the board, the results screen and in the history.

const SceneRouterScript := preload("res://scripts/autoload/scene_router.gd")
const FINISH := BoardLayout.FINISH_PROGRESS


func _open(screen_id: String, config: MatchConfig) -> Node:
	AppState.match_config = config
	AppState.resume_match = {}
	var scene: PackedScene = load(SceneRouterScript.SCREENS[screen_id])
	var screen := scene.instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	return screen


func _wait_seconds(seconds: float) -> void:
	await tree.create_timer(seconds).timeout


func _close(screen: Node) -> void:
	screen.queue_free()
	await tree.process_frame


func _texts(node: Node, out: PackedStringArray = PackedStringArray()) -> PackedStringArray:
	if node is Label:
		out.append((node as Label).text)
	elif node is Button:
		out.append((node as Button).text)
	for child in node.get_children():
		_texts(child, out)
	return out


func _has_text(node: Node, text: String) -> bool:
	for value in _texts(node):
		if value.contains(text):
			return true
	return false


func _seat_finishes(m: LocalMatch, seat: int) -> Array[GameEvent]:
	while m.state.current_seat() != seat:
		m.state.turn_index = (m.state.turn_index + 1) % m.state.seats.size()
	for pawn in 3:
		m.state.set_pawn_progress(seat, pawn, FINISH)
	m.state.set_pawn_progress(seat, 3, 55)
	m.dice.queue_rolls([1] as Array[int])
	m.roll()
	return m.move(m.legal_moves()[0])


# --- Rules ----------------------------------------------------------------

func test_four_players_play_until_1st_2nd_and_3rd() -> void:
	var m := LocalMatch.new(MatchConfig.create(ClassicMode.ID, 4))
	assert_eq(GameEvent.count(_seat_finishes(m, 2), GameEvent.Type.GAME_OVER), 0, "1st place does not end the match")
	assert_eq(m.state.current_seat(), 3, "next player still racing")
	assert_eq(GameEvent.count(_seat_finishes(m, 0), GameEvent.Type.GAME_OVER), 0, "2nd place does not end the match")
	assert_eq(m.state.current_seat(), 1, "finished players are skipped")
	var events := _seat_finishes(m, 3)
	assert_eq(int(GameEvent.first(events, GameEvent.Type.PLAYER_FINISHED).data["place"]), 3, "3rd place")
	assert_eq(m.state.phase, MatchState.Phase.GAME_OVER, "ends once 3rd is decided")
	assert_eq(m.ranking(), [2, 0, 3, 1] as Array[int], "the last player left is 4th")


func test_two_players_still_end_at_the_winner() -> void:
	var m := LocalMatch.new(MatchConfig.create(ClassicMode.ID, 2))
	_seat_finishes(m, 2)
	assert_eq(m.state.phase, MatchState.Phase.GAME_OVER)
	assert_eq(m.ranking(), [2, 0] as Array[int])


func test_old_saves_also_play_on() -> void:
	var config := MatchConfig.create(ClassicMode.ID, 3)
	var data := MatchSave.capture(config, LocalMatch.new(config).state)
	# Saves from before the change stored the old default.
	(data["config"]["rules"] as Dictionary)["play_until_one_left"] = false
	var restored := MatchSave.restore_config(JSON.parse_string(JSON.stringify(data)))
	assert_not_null(restored, "save restored")
	if restored != null:
		assert_true(restored.rules.play_until_one_left, "a continued match plays on for every place")


# --- Board ----------------------------------------------------------------

func skip_after_the_winner_the_board_keeps_going_and_shows_1st_place() -> void:
	var screen: Node = await _open("game", MatchConfig.create(ClassicMode.ID, 3))
	var local_match: LocalMatch = screen.get("local_match")
	for pawn in 3:
		local_match.state.set_pawn_progress(0, pawn, FINISH)
	local_match.state.set_pawn_progress(0, 3, 55)
	local_match.dice.queue_rolls([1] as Array[int])
	SceneRouter.last_requested = ""
	screen.call("_on_dice_pressed")
	await _wait_seconds(4.0)
	assert_eq(local_match.state.phase, MatchState.Phase.AWAITING_ROLL, "the others play on")
	assert_eq(local_match.state.current_seat(), 1, "Green's turn")
	assert_true(SceneRouter.last_requested != "result", "no results yet")
	var status: Label = (screen.get("_status_labels") as Dictionary)[0]
	assert_eq(status.text, "1st place", "Red's panel shows 1st place")
	await _close(screen)


func test_bots_hurry_once_only_bots_are_racing() -> void:
	var screen: Node = await _open("game", MatchConfig.create(ClassicMode.ID, 3, 2))
	var local_match: LocalMatch = screen.get("local_match")
	assert_false(screen.call("_only_bots_racing"), "you are still racing")
	local_match.state.finish_order.append(0)
	assert_true(screen.call("_only_bots_racing"), "you finished: only bots left")
	assert_true(float(screen.call("_bot_pause", 1.0)) < 0.5, "bots play faster")
	await _close(screen)


func test_finished_online_player_can_watch_or_leave_with_place_kept() -> void:
	var screen: Node = await _open("game", MatchConfig.create(ClassicMode.ID, 3))
	var old_seat := OnlineService.local_seat
	screen.set("_online", true)
	OnlineService.local_seat = 0
	var local_match: LocalMatch = screen.get("local_match")
	assert_true(str(screen.call("_waiting_text", "roll", 1)).begins_with("Waiting for"), "still racing: waiting")
	local_match.state.finish_order.append(0)
	assert_true(str(screen.call("_waiting_text", "roll", 1)).begins_with("You finished 1st!"), "finished: told your place")
	screen.call("handle_back")
	assert_true(_has_text(screen, "Leave (place kept)"), "leaving keeps your place")
	assert_true(_has_text(screen, "Watch the Game"), "or stay and watch")
	assert_false(_has_text(screen, "Forfeit and Leave"), "it is not a forfeit")
	screen.set("_online", false)
	OnlineService.local_seat = old_seat
	await _close(screen)


func test_snakes_and_ladders_plays_on_after_100() -> void:
	var config := MatchConfig.create(SnakesLaddersMode.ID, 3)
	config.board_id = "classic"
	var screen: Node = await _open("snl_game", config)
	var snl_match: SnlMatch = screen.get("snl_match")
	snl_match.state.set_position(0, 97)
	(screen.get("board") as SnlBoardView).sync(snl_match.state)
	snl_match.dice.queue_rolls([3] as Array[int])
	SceneRouter.last_requested = ""
	screen.call("_on_dice_pressed")
	await _wait_seconds(4.0)
	assert_eq(snl_match.state.phase, SnlState.Phase.AWAITING_ROLL, "the others play on")
	assert_true(SceneRouter.last_requested != "result", "no results yet")
	var status: Label = (screen.get("_status_labels") as Dictionary)[0]
	assert_eq(status.text, "1st place", "Red's panel shows 1st place")
	await _close(screen)


# --- Results and history -------------------------------------------------

func test_results_show_every_place_and_yours() -> void:
	var keep := {"config": AppState.match_config, "ranking": AppState.last_ranking.duplicate(), "online": AppState.last_match_online, "pending": AppState.last_match_pending}
	AppState.last_ranking = [1, 0, 2, 3] as Array[int]
	AppState.last_match_online = false
	AppState.last_match_pending = false
	var screen: Node = await _open("result", MatchConfig.create(ClassicMode.ID, 4, 3))
	for place in ["1st", "2nd", "3rd", "4th"]:
		assert_true(_texts(screen).has(place), "%s listed" % place)
	assert_true(_has_text(screen, "You finished 2nd"), "you against bots: your place")
	await _close(screen)
	# Pass and play: nobody is "you".
	screen = await _open("result", MatchConfig.create(ClassicMode.ID, 4))
	assert_false(_has_text(screen, "You finished"), "pass and play: no 'you' line")
	await _close(screen)
	AppState.match_config = keep.config
	AppState.last_ranking = keep.ranking
	AppState.last_match_online = keep.online
	AppState.last_match_pending = keep.pending


func test_history_keeps_your_place() -> void:
	var profile := AppState.profile_cloud_data()
	var keep := {"config": AppState.match_config, "ranking": AppState.last_ranking.duplicate(), "online": AppState.last_match_online, "pending": AppState.last_match_pending}
	AppState.match_config = MatchConfig.create(ClassicMode.ID, 3, 2)
	AppState.last_ranking = [2, 1, 0] as Array[int]
	AppState.last_match_online = false
	AppState.last_match_pending = true
	AppState.record_completed_match()
	assert_eq(int(AppState.match_history[0].get("place", 0)), 3, "you came 3rd")
	AppState.games_played = int(profile.games_played)
	AppState.games_won = int(profile.games_won)
	AppState.match_history.assign(profile.match_history)
	AppState._apply_rewards_data(profile.rewards)
	AppState.match_config = keep.config
	AppState.last_ranking = keep.ranking
	AppState.last_match_online = keep.online
	AppState.last_match_pending = keep.pending
	AppState.save_profile()
