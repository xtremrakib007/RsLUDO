extends "res://tests/test_case.gd"


func test_match_config_can_mix_humans_and_bots() -> void:
	var config := MatchConfig.create(ClassicMode.ID, 4, 2)
	assert_eq(config.human_count(), 2)
	assert_eq(config.bot_count(), 2)
	assert_true(config.is_bot(2))
	assert_true(config.is_bot(3))
	assert_false(config.is_bot(0))


func test_at_least_one_human_must_remain() -> void:
	var config := MatchConfig.create(ClassicMode.ID, 2)
	assert_true(config.set_player_control(1, LudoPlayer.ControlType.COMPUTER))
	assert_false(config.set_player_control(0, LudoPlayer.ControlType.COMPUTER))
	assert_eq(config.human_count(), 1)


func test_bot_chooses_a_legal_move() -> void:
	var config := MatchConfig.create(ClassicMode.ID, 2)
	var match_game := LocalMatch.new(config, Dice.new(13))
	match_game.dice.queue_rolls([6] as Array[int])
	match_game.roll()
	var legal_moves := match_game.legal_moves()
	var move := LudoBot.choose_move(match_game.state, match_game.rules, legal_moves)
	assert_not_null(move)
	assert_true(legal_moves.has(move))


func test_bot_values_capturing_a_single_pawn_but_not_landing_on_a_pair() -> void:
	var config := MatchConfig.create(ClassicMode.ID, 4)
	var state := MatchState.create(config.seats())
	var rules := LudoRulesConfig.classic()
	state.set_pawn_progress(1, 0, 2)
	state.set_pawn_progress(1, 1, 2)  # seat-1 pair on track 15
	state.set_pawn_progress(2, 0, 44)  # lone seat-2 pawn on track 18
	state.set_pawn_progress(0, 0, 12)
	var onto_pair := LudoRules.capture_victims(state, rules, 0, 15, 1)
	var onto_single := LudoRules.capture_victims(state, rules, 0, 18, 1)
	assert_eq(onto_pair.size(), 0, "one pawn captures nothing on a pair")
	assert_eq(onto_single.size(), 1, "one pawn captures a lone pawn")
	assert_eq(LudoRules.capture_victims(state, rules, 0, 15, 2).size(), 2, "two pawns capture the pair")
	var to_pair := LudoMove.new(0, 0, 12, 15)
	var to_single := LudoMove.new(0, 0, 12, 18)
	assert_true(LudoBot.score_move(state, rules, to_single) > LudoBot.score_move(state, rules, to_pair) + 60.0, "bot prefers the real capture")
