extends "res://tests/test_case.gd"
## Coins for finished matches, the daily bonus popup and the leaderboard screen.

const SceneRouterScript := preload("res://scripts/autoload/scene_router.gd")

var _saved: Dictionary = {}


func _keep() -> void:
	_saved = {
		"profile": AppState.profile_cloud_data(), "config": AppState.match_config, "ranking": AppState.last_ranking.duplicate(),
		"online": AppState.last_match_online, "pending": AppState.last_match_pending, "account": OnlineService.account.duplicate(),
		"prompt": AppState.daily_prompt_shown, "tutorial": AppState.tutorial,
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
	AppState.daily_prompt_shown = _saved.prompt
	AppState.tutorial = _saved.tutorial
	OnlineService.account = _saved.account
	AppState.save_profile()


func _finish(config: MatchConfig, ranking: Array[int], online: bool = false) -> int:
	var before := AppState.coins
	AppState.match_config = config
	AppState.last_ranking = ranking
	AppState.last_match_online = online
	AppState.last_match_pending = true
	AppState.record_completed_match()
	return AppState.coins - before


func test_match_coins_table() -> void:
	assert_eq(Rewards.match_coins(true, 1, false, true, true), 100, "online win")
	assert_eq(Rewards.match_coins(true, 2, false, false, true), 40, "online 2nd")
	assert_eq(Rewards.match_coins(true, 3, false, false, true), 20, "online 3rd")
	assert_eq(Rewards.match_coins(true, 4, false, false, true), 10, "online 4th")
	assert_eq(Rewards.match_coins(false, 1, false, true, true), 50, "win against bots")
	assert_eq(Rewards.match_coins(true, 0, true, true, true), 100, "online Team Up win")
	assert_eq(Rewards.match_coins(true, 0, true, false, true), 10, "online Team Up loss")
	assert_eq(Rewards.match_coins(false, 0, false, false, false), Rewards.SHARED_MATCH_COINS, "pass and play")
	assert_eq(Rewards.match_coins(true, 1, false, true, true, true), 50, "online win with bots pays half")
	assert_eq(Rewards.match_coins(false, 1, false, true, true, true), 50, "offline bot matches already pay the bot amount")


func test_online_coins_follow_the_server() -> void:
	_keep()
	var saved_result := OnlineService.last_result
	var saved_player := OnlineService.player_id
	OnlineService.player_id = "me"
	OnlineService.last_result = {"bots": true, "players": [{"player_id": "me", "place": 1, "coins": 50}, {"player_id": "bot-1", "place": 2, "coins": 0, "bot": true}]}
	var online := MatchConfig.create(ClassicMode.ID, 2)
	online.owner_seat = 0
	assert_eq(_finish(online, [0, 2] as Array[int], true), 50, "the server's amount for a win with bots")
	OnlineService.last_result = saved_result
	OnlineService.player_id = saved_player
	_restore()


func test_finished_matches_pay_coins_once() -> void:
	_keep()
	assert_eq(_finish(MatchConfig.create(ClassicMode.ID, 4, 3), [0, 1, 2, 3] as Array[int]), 50, "you beat the bots")
	assert_eq(AppState.last_match_coins, 50, "the result screen knows the amount")
	assert_eq(int(AppState.match_history[0].coins), 50, "history keeps it")
	var before := AppState.coins
	AppState.record_completed_match()
	assert_eq(AppState.coins, before, "the same match pays once")
	assert_eq(_finish(MatchConfig.create(ClassicMode.ID, 4, 3), [1, 2, 0, 3] as Array[int]), 10, "3rd against bots")
	var online := MatchConfig.create(ClassicMode.ID, 4)
	online.owner_seat = 1
	assert_eq(_finish(online, [3, 1, 0, 2] as Array[int], true), 40, "2nd online")
	var team := MatchConfig.create(ClassicMode.ID, 4)
	team.team_mode = true
	team.owner_seat = 0
	assert_eq(_finish(team, [2, 1, 0, 3] as Array[int], true), 100, "your partner won online")
	var pass_and_play := MatchConfig.create(ClassicMode.ID, 2)
	assert_eq(_finish(pass_and_play, [2, 0] as Array[int]), Rewards.SHARED_MATCH_COINS, "pass and play pays everyone a little")
	_restore()


func test_result_screen_shows_coins_won() -> void:
	_keep()
	AppState.match_config = MatchConfig.create(ClassicMode.ID, 4, 3)
	AppState.last_ranking = [0, 1, 2, 3] as Array[int]
	AppState.last_match_online = false
	AppState.last_match_pending = true
	var screen: Node = load(SceneRouterScript.SCREENS["result"]).instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	assert_not_null(screen.find_child("CoinsWon", true, false), "+coins line shown")
	assert_eq(AppState.coins, 50, "coins added")
	screen.queue_free()
	await tree.process_frame
	_restore()


func test_home_offers_the_daily_bonus_once() -> void:
	_keep()
	AppState.daily_prompt_shown = false
	# New players are offered the lesson first (test_tutorial.gd).
	AppState.tutorial = AppState.Tutorial.SKIPPED
	var created := not AppState.has_profile()
	if created:
		AppState.guest_name = "Tester"
	var home: Node = load(SceneRouterScript.SCREENS["home"]).instantiate()
	tree.root.add_child(home)
	await tree.process_frame
	var popup := home.find_child("DailyBonus", true, false)
	assert_not_null(popup, "daily bonus popup shown")
	assert_not_null(home.find_child("NavLeaderboard", true, false), "home has a leaderboard button")
	var claim := home.find_child("ClaimDaily", true, false) as Button
	assert_not_null(claim, "claim button")
	if claim != null:
		claim.pressed.emit()
	assert_eq(AppState.coins, Rewards.DAILY_COINS[0], "claimed from the popup")
	assert_false(AppState.can_claim_daily(), "once a day")
	home.queue_free()
	await tree.process_frame
	# A second home screen in the same session does not ask again.
	AppState.daily_last_day = -1
	var again: Node = load(SceneRouterScript.SCREENS["home"]).instantiate()
	tree.root.add_child(again)
	await tree.process_frame
	assert_true(again.find_child("DailyBonus", true, false) == null, "asked once per app start")
	again.queue_free()
	await tree.process_frame
	if created:
		AppState.guest_name = ""
	_restore()


func test_leaderboard_screen_shows_ranks_and_your_place() -> void:
	_keep()
	OnlineService.account = {"account_id": "me", "display_name": "Me", "stats": {}}
	var screen: Node = load(SceneRouterScript.SCREENS["leaderboard"]).instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	var entries := [
		{"rank": 1, "player_id": "a", "display_name": "Ana", "coins_won": 300, "wins": 3, "games_played": 3, "tournament_wins": 1},
		{"rank": 2, "player_id": "me", "display_name": "Me", "coins_won": 140, "wins": 1, "games_played": 2, "tournament_wins": 0},
	]
	screen.call("select_scope", "all")
	screen.call("_on_message", {"type": "LEADERBOARD", "scope": "all", "entries": entries, "me": entries[1], "total": 2})
	await tree.process_frame
	assert_eq(_count(screen, "Entry"), 2, "two players listed")
	assert_true(_has_text(screen, "#2"), "your rank shown")
	screen.call("select_scope", "friends")
	screen.call("_on_message", {"type": "LEADERBOARD", "scope": "all", "entries": entries, "me": entries[1], "total": 2})
	await tree.process_frame
	assert_eq(_count(screen, "Entry"), 0, "a reply for another tab is ignored")
	screen.call("_on_message", {"type": "LEADERBOARD", "scope": "friends", "entries": [entries[1]], "me": {"rank": 1, "display_name": "Me", "coins_won": 140}, "total": 1})
	await tree.process_frame
	assert_eq(_count(screen, "Entry"), 1, "played-with list")
	screen.queue_free()
	await tree.process_frame
	# Guests are asked to sign in for a rank.
	OnlineService.account = {}
	var guest: Node = load(SceneRouterScript.SCREENS["leaderboard"]).instantiate()
	tree.root.add_child(guest)
	await tree.process_frame
	guest.call("select_scope", "all")
	assert_not_null(guest.find_child("SignIn", true, false), "sign-in button for guests")
	guest.queue_free()
	await tree.process_frame
	_restore()


func _count(node: Node, node_name: String) -> int:
	var total := 0
	for child in node.find_children("*" + node_name + "*", "", true, false):
		if not child.is_queued_for_deletion():
			total += 1
	return total


func _has_text(node: Node, text: String) -> bool:
	if node is Label and (node as Label).text == text:
		return true
	for child in node.get_children():
		if _has_text(child, text):
			return true
	return false


func _find_button(node: Node, prefix: String) -> Button:
	if node is Button and (node as Button).text.begins_with(prefix):
		return node
	for child in node.get_children():
		var found := _find_button(child, prefix)
		if found != null:
			return found
	return null
