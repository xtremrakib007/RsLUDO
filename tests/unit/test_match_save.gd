extends "res://tests/test_case.gd"
## Saving an unfinished offline match and continuing it (on this device or from the server).


## Round-trips through JSON text, as the save file and the server do.
func _through_json(data: Dictionary) -> Dictionary:
	return JSON.parse_string(JSON.stringify(data))


func test_classic_match_round_trips() -> void:
	var config := MatchConfig.create(ClassicMode.ID, 4, 2)
	config.players[0].display_name = "Rakib"
	config.rules.blocks_enabled = true
	var game := LocalMatch.new(config)
	game.state.set_pawn_progress(0, 0, 12)
	game.state.set_pawn_progress(1, 3, 56)
	game.state.set_pawn_progress(3, 2, 51)
	game.state.turn_index = 2
	game.state.phase = MatchState.Phase.AWAITING_MOVE
	game.state.last_roll = 6
	game.state.consecutive_sixes = 1
	var data := _through_json(MatchSave.capture(config, game.state))
	assert_true(MatchSave.is_valid(data), "saved match is valid")
	var restored_config := MatchSave.restore_config(data)
	assert_not_null(restored_config, "config restored")
	assert_eq(restored_config.mode_id, ClassicMode.ID, "mode")
	assert_eq(restored_config.seats(), config.seats(), "seats")
	assert_eq(restored_config.players[0].display_name, "Rakib", "player name")
	assert_eq(restored_config.bot_count(), 2, "bots kept")
	assert_true(restored_config.rules.blocks_enabled, "house rules kept")
	var state := MatchSave.restore_ludo_state(data, restored_config)
	assert_not_null(state, "state restored")
	for seat in config.seats():
		for pawn in BoardLayout.PAWNS_PER_PLAYER:
			assert_eq(state.pawn_progress(seat, pawn), game.state.pawn_progress(seat, pawn), "pawn %d/%d" % [seat, pawn])
	assert_eq(state.turn_index, 2, "turn")
	assert_eq(state.phase, MatchState.Phase.AWAITING_MOVE, "phase")
	assert_eq(state.last_roll, 6, "roll")
	# The restored match plays on: the pending six can be used.
	var resumed := LocalMatch.new(restored_config)
	resumed.state = state
	assert_false(resumed.legal_moves().is_empty(), "moves available after restoring")


func test_team_up_settings_round_trip() -> void:
	var config := MatchConfig.create(ClassicMode.ID, 4, 3)
	config.team_mode = true
	config.set_team(1, 0)
	config.set_team(2, 1)
	config.friendly_capture = false
	var data := _through_json(MatchSave.capture(config, LocalMatch.new(config).state))
	var restored := MatchSave.restore_config(data)
	assert_true(restored.team_mode, "team mode")
	assert_eq(restored.team_for_seat(1), 0, "team of seat 1")
	assert_eq(restored.team_for_seat(2), 1, "team of seat 2")
	assert_false(restored.friendly_capture, "friendly capture")
	var state := MatchSave.restore_ludo_state(data, restored)
	assert_true(state.team_mode and not state.friendly_capture, "state uses the team settings")
	assert_eq(MatchSave.describe(data), "Classic Ludo - Team Up", "description")


func test_snakes_and_ladders_round_trips() -> void:
	var config := MatchConfig.create(SnakesLaddersMode.ID, 2, 1)
	config.board_id = SnlBoards.all()[SnlBoards.all().size() - 1].id
	config.snl_rules.six_to_start = true
	var game := SnlMatch.new(config)
	game.state.set_position(0, 47)
	game.state.set_position(2, 3)
	game.state.turn_index = 1
	var data := _through_json(MatchSave.capture(config, game.state))
	assert_true(MatchSave.is_valid(data), "saved match is valid")
	var restored_config := MatchSave.restore_config(data)
	assert_eq(restored_config.board_id, config.board_id, "board")
	assert_true(restored_config.snl_rules.six_to_start, "rules")
	var state := MatchSave.restore_snl_state(data, restored_config)
	assert_eq(state.position_of(0), 47, "red square")
	assert_eq(state.position_of(2), 3, "yellow square")
	assert_eq(state.turn_index, 1, "turn")


func test_damaged_saves_are_rejected() -> void:
	var config := MatchConfig.create(ClassicMode.ID, 2)
	var data := _through_json(MatchSave.capture(config, LocalMatch.new(config).state))
	assert_false(MatchSave.is_valid({}), "empty")
	assert_false(MatchSave.is_valid({"cleared": true, "saved_at": 5}), "cleared marker")
	var bad_mode := data.duplicate(true)
	bad_mode["mode_id"] = "chess"
	assert_false(MatchSave.is_valid(bad_mode), "unknown mode")
	var bad_seat := data.duplicate(true)
	bad_seat["config"]["players"][1]["seat"] = 1
	assert_true(MatchSave.restore_config(bad_seat) == null, "2 players must sit opposite")
	var bad_pawn := data.duplicate(true)
	bad_pawn["state"]["progress"]["0"][0] = 99
	assert_true(MatchSave.restore_ludo_state(bad_pawn, config) == null, "pawn off the board")
	var bad_turn := data.duplicate(true)
	bad_turn["state"]["turn_index"] = 7
	assert_true(MatchSave.restore_ludo_state(bad_turn, config) == null, "turn out of range")


func test_newer_cloud_copy_wins_and_cleared_match_stays_cleared() -> void:
	var saved_match := AppState.saved_match
	var played := AppState.games_played
	var won := AppState.games_won
	var history := AppState.match_history.duplicate(true)
	var stamp := AppState.profile_saved_at
	var config := MatchConfig.create(ClassicMode.ID, 2)
	var local := MatchSave.capture(config, LocalMatch.new(config).state)
	local["saved_at"] = 1000.0
	AppState.saved_match = local
	var older := local.duplicate(true)
	older["saved_at"] = 900.0
	assert_false(AppState.merge_cloud_match(older), "older server copy is ignored")
	var newer := local.duplicate(true)
	newer["saved_at"] = 1100.0
	newer["state"]["turn_index"] = 1
	assert_true(AppState.merge_cloud_match(newer), "newer server copy is taken")
	assert_eq(int(AppState.saved_match["state"]["turn_index"]), 1, "server position used")
	AppState.saved_match = {"cleared": true, "saved_at": 1200.0}
	assert_false(AppState.merge_cloud_match(newer), "a match finished here is not brought back")
	assert_false(AppState.has_saved_match(), "nothing to continue")

	# A device with no stats yet takes the account's stats even if its clock says newer.
	AppState.games_played = 0
	AppState.games_won = 0
	AppState.match_history.clear()
	AppState.profile_saved_at = 5000.0
	assert_true(AppState.merge_cloud_profile({"saved_at": 10.0, "games_played": 7, "games_won": 3, "match_history": [{"winner": "A"}]}), "fresh device takes account stats")
	assert_eq(AppState.games_played, 7, "games played")
	assert_eq(AppState.games_won, 3, "games won")
	assert_false(AppState.merge_cloud_profile({"saved_at": 5.0, "games_played": 1}), "older stats ignored once there are local stats")

	AppState.saved_match = saved_match
	AppState.games_played = played
	AppState.games_won = won
	AppState.match_history.assign(history)
	AppState.profile_saved_at = stamp
	AppState.save_profile()
