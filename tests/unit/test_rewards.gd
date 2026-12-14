extends "res://tests/test_case.gd"
## Win counting, daily bonus, achievements, dice styles and weekly events.

const SceneRouterScript := preload("res://scripts/autoload/scene_router.gd")

var _saved: Dictionary = {}


func _keep() -> void:
	_saved = {
		"profile": AppState.profile_cloud_data(), "config": AppState.match_config, "ranking": AppState.last_ranking.duplicate(),
		"online": AppState.last_match_online, "pending": AppState.last_match_pending,
	}
	AppState.games_played = 0
	AppState.games_won = 0
	AppState.match_history.clear()
	AppState._apply_rewards_data({})


func _restore() -> void:
	var profile: Dictionary = _saved.profile
	AppState.games_played = int(profile.games_played)
	AppState.games_won = int(profile.games_won)
	AppState.match_history.assign(profile.match_history)
	AppState._apply_rewards_data(profile.rewards)
	AppState.match_config = _saved.config
	AppState.last_ranking = _saved.ranking
	AppState.last_match_online = _saved.online
	AppState.last_match_pending = _saved.pending
	AppState.save_profile()


func _finish(config: MatchConfig, ranking: Array[int], online: bool = false) -> void:
	AppState.match_config = config
	AppState.last_ranking = ranking
	AppState.last_match_online = online
	AppState.last_match_pending = true
	AppState.record_completed_match()


func test_offline_wins_count_for_the_first_human_seat() -> void:
	_keep()
	var config := MatchConfig.create(ClassicMode.ID, 4, 3)
	assert_eq(config.owner_seat, 0, "you sit at the first seat")
	_finish(config, [0, 1, 2, 3] as Array[int])
	assert_eq(AppState.games_won, 1, "your win counts even with the default name")
	assert_true(AppState.match_history[0].won, "history marks it won")
	AppState.record_completed_match()
	assert_eq(AppState.games_played, 1, "the same match is not counted twice")
	_finish(config, [2, 0, 1, 3] as Array[int])
	assert_eq(AppState.games_played, 2, "loss counted as a game")
	assert_eq(AppState.games_won, 1, "a bot's win is not yours")
	assert_eq(AppState.stat("wins_classic"), 1, "classic wins")
	assert_eq(AppState.stat("games_classic"), 2, "classic games")
	_restore()


func test_team_and_online_wins() -> void:
	_keep()
	var team := MatchConfig.create(ClassicMode.ID, 4, 3)
	team.team_mode = true
	_finish(team, [2, 0, 1, 3] as Array[int])
	assert_eq(AppState.games_won, 1, "your teammate's win is your team's win")
	assert_eq(AppState.stat("wins_team"), 1, "team wins")
	var online := MatchConfig.create(ClassicMode.ID, 2)
	online.owner_seat = 2
	_finish(online, [2, 0] as Array[int], true)
	assert_eq(AppState.games_won, 2, "online win counts for your own seat")
	assert_eq(AppState.stat("wins_online"), 1, "online wins")
	assert_eq(AppState.stat("games_online"), 1, "online games")
	_restore()


func test_owner_moves_when_your_seat_becomes_a_bot() -> void:
	var config := MatchConfig.create(SnakesLaddersMode.ID, 4)
	assert_true(config.set_player_control(0, LudoPlayer.ControlType.COMPUTER), "first seat can become a bot")
	assert_eq(config.owner_seat, 1, "you move to the next human seat")
	var data: Dictionary = JSON.parse_string(JSON.stringify(MatchSave.capture(config, SnlMatch.new(config).state)))
	assert_eq(MatchSave.restore_config(data).owner_seat, 1, "saved games keep your seat")


func test_daily_bonus_streak() -> void:
	_keep()
	var day := 20000
	assert_true(AppState.can_claim_daily(day), "first bonus ready")
	assert_eq(AppState.claim_daily(day), Rewards.DAILY_COINS[0], "day 1 coins")
	assert_false(AppState.can_claim_daily(day), "once a day")
	assert_eq(AppState.claim_daily(day), 0, "no second claim")
	assert_eq(AppState.claim_daily(day + 1), Rewards.DAILY_COINS[1], "day 2 continues the streak")
	assert_eq(AppState.daily_streak, 2, "streak 2")
	assert_eq(AppState.claim_daily(day + 3), Rewards.DAILY_COINS[0], "a missed day restarts the streak")
	for i in 7:
		AppState.claim_daily(day + 4 + i)
	assert_eq(AppState.stat("best_streak"), 8, "best streak kept")
	assert_true(AppState.can_claim_achievement("streak_7"), "7-day streak achievement unlocked")
	_restore()


func test_achievements_and_dice_styles() -> void:
	_keep()
	assert_false(AppState.can_claim_achievement("first_win"), "locked before winning")
	_finish(MatchConfig.create(ClassicMode.ID, 2, 1), [0, 2] as Array[int])
	assert_true(AppState.can_claim_achievement("first_win"), "unlocked by a win")
	assert_eq(AppState.claim_achievement("first_win"), 100, "coins for the achievement")
	assert_eq(AppState.claim_achievement("first_win"), 0, "claimed once")
	assert_false(AppState.buy_dice("gold"), "not enough coins")
	assert_eq(AppState.dice_style, "classic", "still classic")
	AppState.coins = 600
	assert_true(AppState.buy_dice("gold"), "bought")
	assert_eq(AppState.coins, 100, "price paid")
	assert_eq(AppState.dice_colors()[0], Color("ffd65a"), "gold dice used in matches")
	assert_true(AppState.buy_dice("classic"), "switch back for free")
	assert_true(AppState.buy_dice("gold"), "owned styles are free to reuse")
	assert_eq(AppState.coins, 100, "no second charge")
	assert_false(AppState.buy_dice("nonexistent"), "unknown style")
	_restore()


func test_weekly_event_progress_and_claim() -> void:
	_keep()
	var info := AppState.current_event()
	var event: Dictionary = info.event
	assert_eq(int(info.progress), 0, "starts at zero")
	assert_true(int(info.days_left) >= 1 and int(info.days_left) <= 7, "days left in the week")
	# Play matches that count for this week's challenge.
	var stat := str(event.stat)
	var mode_id := SnakesLaddersMode.ID if stat.ends_with(SnakesLaddersMode.ID) else ClassicMode.ID
	for i in int(event.target):
		var config := MatchConfig.create(mode_id, 4, 3)
		config.team_mode = stat.ends_with("team")
		_finish(config, [0, 1, 2, 3] as Array[int], stat.ends_with("online"))
	assert_eq(int(AppState.current_event().progress), int(event.target), "challenge complete")
	var before := AppState.coins
	assert_eq(AppState.claim_event(), int(event.coins), "reward paid")
	assert_eq(AppState.coins, before + int(event.coins), "coins added")
	assert_eq(AppState.claim_event(), 0, "only once a week")
	var next_week := Rewards.today() + 7
	assert_eq(int(AppState.current_event(next_week).progress), 0, "a new week starts fresh")
	assert_true(Rewards.event_for_week(Rewards.week_of(next_week)).id != event.id, "and has a new challenge")
	_restore()


func test_rewards_travel_with_the_cloud_profile() -> void:
	_keep()
	AppState.coins = 450
	AppState.claimed_achievements = ["first_win"]
	AppState.owned_dice = ["classic", "ruby"]
	AppState.dice_style = "ruby"
	var data: Dictionary = JSON.parse_string(JSON.stringify(AppState.profile_cloud_data()))
	AppState._apply_rewards_data({})
	AppState.profile_saved_at = 0.0
	data.saved_at = 10.0
	assert_true(AppState.merge_cloud_profile(data), "fresh device takes the account's rewards")
	assert_eq(AppState.coins, 450, "coins")
	assert_eq(AppState.dice_style, "ruby", "dice style")
	assert_true("first_win" in AppState.claimed_achievements, "claimed achievements")
	_restore()


func test_rewards_and_events_screens_work() -> void:
	_keep()
	var rewards: Node = load(SceneRouterScript.SCREENS["rewards"]).instantiate()
	tree.root.add_child(rewards)
	await tree.process_frame
	var claim := _find_button(rewards, "CLAIM")
	assert_not_null(claim, "daily bonus button")
	if claim != null:
		claim.pressed.emit()
	assert_eq(AppState.coins, Rewards.DAILY_COINS[0], "claimed from the screen")
	assert_not_null(_find_button(rewards, "COME BACK TOMORROW"), "button changes after claiming")
	rewards.queue_free()
	await tree.process_frame
	var events: Node = load(SceneRouterScript.SCREENS["events"]).instantiate()
	tree.root.add_child(events)
	await tree.process_frame
	assert_not_null(_find_button(events, "PLAY NOW"), "event offers a game")
	assert_not_null(_find_button(events, "OPEN TOURNAMENTS"), "events link to cups")
	events.queue_free()
	await tree.process_frame
	_restore()


func _find_button(node: Node, prefix: String) -> Button:
	if node is Button and (node as Button).text.begins_with(prefix):
		return node
	for child in node.get_children():
		var found := _find_button(child, prefix)
		if found != null:
			return found
	return null
