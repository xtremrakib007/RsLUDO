extends "res://tests/test_case.gd"
## The offline bots choose exactly like the online ones (server/src/bot.js), and quickly.


func test_same_choices_as_the_online_bots() -> void:
	var positions: Array = JSON.parse_string(FileAccess.get_file_as_string("res://tests/fixtures/bot_positions.json"))
	assert_true(positions.size() >= 250)
	var slowest := 0
	for p: Dictionary in positions:
		var seats: Array[int] = []
		seats.assign(p.seats)
		var state := MatchState.create(seats, p.mode == "team", {}, false)
		for i in seats.size():
			for pawn in 4:
				state.set_pawn_progress(seats[i], pawn, int(p.progress[i][pawn]))
		state.turn_index = int(p.turn_index)
		state.last_roll = int(p.last_roll)
		state.consecutive_sixes = int(p.consecutive_sixes)
		state.finish_order.assign(p.finish_order)
		state.phase = MatchState.Phase.AWAITING_MOVE
		var rules := LudoRulesConfig.classic()
		rules.first_capture_wins = p.mode == "kill"
		var started := Time.get_ticks_usec()
		var move := LudoBot.choose_move(state, rules, LudoRules.legal_moves(state, rules, state.last_roll))
		slowest = maxi(slowest, Time.get_ticks_usec() - started)
		assert_eq(move.to, int(p.to), JSON.stringify(p))
	print("        slowest bot choice: %.1f ms" % (slowest / 1000.0))
	assert_true(slowest < 200000, "a choice takes no noticeable time (%d us)" % slowest)
