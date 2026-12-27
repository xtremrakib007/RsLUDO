extends "res://tests/test_case.gd"
## The lobby-style Home and the play-mode picker: what each way to play offers,
## what START and JOIN hand over, and that Home's tiles open real screens.

const SceneRouterScript := preload("res://scripts/autoload/scene_router.gd")
const OnlineScreenScript := preload("res://scripts/ui/screens/online_screen.gd")
const HomeScreenScript := preload("res://scripts/ui/screens/home_screen.gd")


func _open(screen_id: String) -> Node:
	var screen: Node = load(SceneRouterScript.SCREENS[screen_id]).instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	return screen


func _close(screen: Node) -> void:
	screen.queue_free()
	await tree.process_frame
	AppState.pending_play = {}
	AppState.pending_online_action = {}


func test_variations_for_each_way_to_play() -> void:
	assert_eq(PlayChoices.variations(PlayChoices.ONLINE), ["classic", "quick"])
	assert_eq(PlayChoices.variations(PlayChoices.FRIENDS), ["classic", "quick"])
	assert_eq(PlayChoices.variations(PlayChoices.OFFLINE), ["classic", "snakes_ladders"], "Quick is online only, Snake Ludo is on this phone only")
	assert_true(PlayChoices.team_allowed("classic", 4))
	assert_false(PlayChoices.team_allowed("classic", 3), "Team Up needs 4 players")
	assert_false(PlayChoices.team_allowed("quick", 4), "Quick is never Team Up")
	assert_false(PlayChoices.team_allowed("snakes_ladders", 4))


func test_start_actions() -> void:
	assert_eq(PlayChoices.start_action(PlayChoices.ONLINE, "classic", 2, false), {"kind": "quick", "count": 2, "team": false, "quick_game": false})
	assert_eq(PlayChoices.start_action(PlayChoices.ONLINE, "classic", 4, true), {"kind": "quick", "count": 4, "team": true, "quick_game": false})
	assert_eq(PlayChoices.start_action(PlayChoices.ONLINE, "quick", 4, true), {"kind": "quick", "count": 4, "team": false, "quick_game": true}, "team dropped for Quick")
	assert_eq(PlayChoices.start_action(PlayChoices.FRIENDS, "classic", 3, true), {"kind": "room", "count": 3, "team": false, "quick_game": false}, "team dropped for 3 players")
	assert_eq(PlayChoices.start_action(PlayChoices.OFFLINE, "snakes_ladders", 2, false), {"kind": "offline", "mode": SnakesLaddersMode.ID, "count": 2, "team": false})
	assert_eq(PlayChoices.start_action(PlayChoices.OFFLINE, "classic", 4, true), {"kind": "offline", "mode": ClassicMode.ID, "count": 4, "team": true})
	assert_eq(PlayChoices.start_action(PlayChoices.OFFLINE, "quick", 4, false).mode, ClassicMode.ID, "an online-only variation falls back to Classic")


func test_room_codes_are_cleaned() -> void:
	assert_eq(PlayChoices.clean_code(" ab12cd34 "), "AB12CD34")
	assert_eq(PlayChoices.clean_code("AB12CD3"), "", "too short")
	assert_eq(PlayChoices.clean_code("AB12-D34"), "", "only letters and numbers")


func test_short_coin_numbers() -> void:
	assert_eq(LobbyKit.short_number(950), "950")
	assert_eq(LobbyKit.short_number(9999), "9999")
	assert_eq(LobbyKit.short_number(14900), "14.9K")
	assert_eq(LobbyKit.short_number(20000), "20K")
	assert_eq(LobbyKit.short_number(2300000), "2.3M")
	assert_eq(LobbyKit.count_text(0), "")
	assert_eq(LobbyKit.count_text(3), "3")
	assert_eq(LobbyKit.count_text(12), "9+")


func test_online_screen_matches_picker_choices() -> void:
	assert_eq(OnlineScreenScript.picker_choice({"kind": "quick", "count": 2, "team": false, "quick_game": false}), {"players": "2", "game": "classic"})
	assert_eq(OnlineScreenScript.picker_choice({"kind": "quick", "count": 4, "team": true, "quick_game": false}), {"players": "4", "game": "team_up"})
	assert_eq(OnlineScreenScript.picker_choice({"kind": "room", "count": 3, "team": false, "quick_game": true}), {"players": "3", "game": "quick"})
	assert_eq(OnlineScreenScript.picker_choice({"kind": "party"}), {"players": "friends", "game": "team_up"})
	assert_eq(OnlineScreenScript.picker_choice({"kind": "join", "code": "AB12CD34"}), {})
	assert_eq(OnlineScreenScript.queued_status_text({"kind": "join", "code": "AB12CD34"}, true), "Joining room AB12CD34...")


func test_online_screen_takes_the_queued_action() -> void:
	AppState.pending_online_action = {"kind": "quick", "count": 2, "team": false, "quick_game": true}
	var screen := await _open("online")
	assert_eq(AppState.pending_online_action, {}, "the action is taken once")
	assert_eq(OnlineService.picked_players, "2", "picker shows 2 players")
	assert_eq(OnlineService.picked_game, "quick", "picker shows Quick")
	assert_eq(screen.get("_queued_action"), {"kind": "quick", "count": 2, "team": false, "quick_game": true}, "waits for the connection")
	screen.call("handle_back")
	assert_eq(screen.get("_queued_action"), {}, "leaving drops it")
	await _close(screen)
	OnlineService.picked_players = "4"
	OnlineService.picked_game = "classic"


func test_picker_offers_team_up_only_for_classic_with_four() -> void:
	AppState.pending_play = {"kind": PlayChoices.ONLINE, "count": 4}
	var screen := await _open("play")
	var team_row: Button = screen.find_child("TeamUp", true, false)
	assert_not_null(team_row, "Team Up switch exists")
	assert_true(team_row.visible, "shown for Classic with 4")
	screen.call("set_team", true)
	assert_true(screen.get("team"))
	screen.call("pick_variation", "quick")
	assert_false(team_row.visible, "hidden for Quick")
	assert_false(screen.get("team"), "turned off with Quick")
	screen.call("pick_variation", "classic")
	screen.call("pick_count", 2)
	assert_false(team_row.visible, "hidden for 2 players")
	assert_not_null(screen.find_child("JoinBar", true, false), "online play has the room code bar")
	await _close(screen)


func test_picker_start_hands_over_to_online_or_lobby() -> void:
	AppState.pending_play = {"kind": PlayChoices.ONLINE, "count": 2}
	var screen := await _open("play")
	screen.call("start")
	assert_eq(SceneRouter.last_requested, "online")
	assert_eq(AppState.pending_online_action, {"kind": "quick", "count": 2, "team": false, "quick_game": false})
	await _close(screen)

	AppState.pending_play = {"kind": PlayChoices.FRIENDS, "count": 4}
	screen = await _open("play")
	(screen.find_child("Code", true, false) as LineEdit).text = "ab12cd34"
	screen.call("join")
	assert_eq(AppState.pending_online_action, {"kind": "join", "code": "AB12CD34"})
	await _close(screen)

	AppState.pending_play = {"kind": PlayChoices.OFFLINE, "count": 4}
	screen = await _open("play")
	assert_true(screen.find_child("JoinBar", true, false) == null, "no room code bar on this phone")
	screen.call("pick_variation", "snakes_ladders")
	screen.call("pick_count", 3)
	screen.call("start")
	assert_eq(SceneRouter.last_requested, "board_select", "Snake Ludo picks a board first")
	assert_eq(AppState.match_config.mode_id, SnakesLaddersMode.ID)
	assert_eq(AppState.match_config.player_count(), 3)
	await _close(screen)


func test_home_tiles_open_real_screens() -> void:
	var screen := await _open("home")
	var expect := {"TwoPlayers": "play", "FourPlayers": "play", "PlayWithFriends": "play", "PassAndPlay": "play", "TeamUpFriends": "online",
		"Settings": "settings", "Me": "profile", "CoinPill": "rewards", "OnlineHub": "online", "Friends": "friends", "Event": "events",
		"NavRewards": "rewards", "NavLeaderboard": "leaderboard", "NavTournaments": "tournaments", "NavProfile": "profile"}
	for node_name in expect:
		var button := screen.find_child(node_name, true, false) as BaseButton
		assert_not_null(button, "home has %s" % node_name)
		if button == null:
			continue
		SceneRouter.last_requested = ""
		button.pressed.emit()
		assert_eq(SceneRouter.last_requested, expect[node_name], "%s opens %s" % [node_name, expect[node_name]])
	assert_eq(AppState.pending_online_action, {"kind": "party"}, "Team Up with a friend asks for a team code")
	assert_eq(screen.find_child("NavHome", true, false).get_signal_connection_list("pressed").size(), 0, "Home in the menu does nothing on Home")
	await _close(screen)


func test_home_menu_items_are_real_screens() -> void:
	for item in HomeScreenScript.nav_items():
		assert_true(SceneRouterScript.SCREENS.has(str(item.id)), "%s is a screen" % item.id)
	assert_eq(HomeScreenScript.wins_text(1), "1 win")
	assert_eq(HomeScreenScript.wins_text(12), "12 wins")
