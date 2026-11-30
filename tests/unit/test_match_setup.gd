extends "res://tests/test_case.gd"


func test_modes_are_registered() -> void:
	assert_not_null(ModeRegistry.get_mode(ClassicMode.ID), "classic mode")
	assert_not_null(ModeRegistry.get_mode(SnakesLaddersMode.ID), "snakes and ladders mode")
	assert_true(ModeRegistry.get_mode("unknown") == null, "unknown mode")
	assert_eq(ModeRegistry.all_modes().size(), 3, "mode count")
	assert_not_null(ModeRegistry.get_mode(TeamLudoMode.ID), "Team Ludo mode")
	for mode in ModeRegistry.all_modes():
		assert_false(mode.title.is_empty(), "%s has a title" % mode.id)
		assert_false(mode.description.is_empty(), "%s has a description" % mode.id)


func test_two_players_sit_opposite() -> void:
	var config := MatchConfig.create(ClassicMode.ID, 2)
	assert_not_null(config, "2-player config")
	assert_eq(config.player_count(), 2, "player count")
	assert_eq(config.seats(), [0, 2] as Array[int], "seats")
	assert_eq(config.players[0].display_name, "Red Player", "default name")
	assert_eq(config.players[1].display_name, "Yellow Player", "default name")
	assert_true(config.player_at_seat(1) == null, "seat 1 is empty")


func test_team_ludo_requires_four_players_and_starts_with_two_teams() -> void:
	assert_true(MatchConfig.create(TeamLudoMode.ID, 2) == null, "Team Ludo requires four players")
	var config := MatchConfig.create(TeamLudoMode.ID, 4)
	assert_not_null(config)
	assert_true(config.is_team_play())
	assert_true(config.validate_team_setup())
	assert_true(config.same_team(0, 2), "red and yellow are teammates")
	assert_true(config.same_team(1, 3), "green and blue are teammates")
	assert_false(config.same_team(0, 1), "opposing teams")


func test_team_assignment_validation_and_randomization() -> void:
	var config := MatchConfig.create(TeamLudoMode.ID, 4)
	config.set_team_for_seat(0, 1)
	assert_false(config.validate_team_setup(), "3 vs 1 assignment is invalid")
	config.set_team_for_seat(2, 1)
	assert_true(config.validate_team_setup(), "two per team is valid")
	config.randomize_teams(123)
	assert_true(config.validate_team_setup(), "random assignment always keeps two per team")


func test_four_players_use_every_seat() -> void:
	var config := MatchConfig.create(SnakesLaddersMode.ID, 4)
	assert_not_null(config, "4-player config")
	assert_eq(config.seats(), [0, 1, 2, 3] as Array[int], "seats")
	for player in config.players:
		assert_eq(player.control_type, LudoPlayer.ControlType.LOCAL_HUMAN, "offline players are local")


func test_unsupported_setups_are_rejected() -> void:
	assert_true(MatchConfig.create(ClassicMode.ID, 5) == null, "5 players")
	assert_true(MatchConfig.create(ClassicMode.ID, 1) == null, "1 player")
	assert_true(MatchConfig.create("unknown", 2) == null, "unknown mode")


func test_modes_open_their_own_screens() -> void:
	assert_eq(ModeRegistry.get_mode(ClassicMode.ID).game_screen, "game")
	assert_eq(ModeRegistry.get_mode(SnakesLaddersMode.ID).game_screen, "snl_game")
	assert_true(ModeRegistry.get_mode(SnakesLaddersMode.ID).has_board_choice, "snakes and ladders has boards to choose")
	assert_false(ModeRegistry.get_mode(ClassicMode.ID).has_board_choice)
	var config := MatchConfig.create(SnakesLaddersMode.ID, 2)
	assert_eq(config.board_id, SnlBoards.all()[0].id, "first board chosen by default")


func test_default_rules_are_traditional() -> void:
	var rules := LudoRulesConfig.classic()
	assert_eq(rules.start_rolls, [6] as Array[int], "six to start")
	assert_true(rules.extra_turn_on_six, "extra turn on six")
	assert_eq(rules.max_consecutive_sixes, 3, "three sixes rule")
	assert_true(rules.extra_turn_on_capture, "extra turn on capture")
	assert_true(rules.exact_roll_to_finish, "exact roll to finish")
	assert_true(rules.safe_squares_enabled, "safe squares")
	assert_true(rules.validate().is_empty(), "default rules are valid")
	assert_false(rules.summary().is_empty(), "rules summary")


func test_rules_round_trip_through_plain_data() -> void:
	var rules := LudoRulesConfig.classic()
	rules.start_rolls = [1, 6] as Array[int]
	rules.max_consecutive_sixes = 0
	rules.blocks_enabled = true
	var data := rules.to_dict()
	var copy := LudoRulesConfig.from_dict(data)
	assert_eq(copy.to_dict(), data, "round trip")
	assert_eq(copy.start_rolls, [1, 6] as Array[int], "start rolls survive")


func test_invalid_rules_are_reported() -> void:
	var rules := LudoRulesConfig.classic()
	rules.start_rolls = [7] as Array[int]
	rules.max_consecutive_sixes = -1
	assert_eq(rules.validate().size(), 2, "two problems")
	rules.start_rolls = [] as Array[int]
	assert_true(rules.validate().size() >= 2, "empty start rolls")


func test_online_is_not_available_offline() -> void:
	assert_false(OnlineService.is_available(), "offline build has no online service")
