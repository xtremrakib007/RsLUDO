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
