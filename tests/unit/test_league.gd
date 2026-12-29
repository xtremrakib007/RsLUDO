extends "res://tests/test_case.gd"
## The weekly league on the Ranks screen and the result popup.

const DATA := {"type": "LEAGUE", "signed_in": true, "tier": 1.0, "ends_in_s": 90000.0, "up": 5.0, "down": 3.0, "down_from": 10.0, "min_points": 100.0,
	"leagues": [{"prizes": [300, 150, 75]}, {"prizes": [600, 300, 150]}, {"prizes": [1000, 500, 250]}, {"prizes": [2000, 1000, 500]}]}


func _texts(node: Node) -> String:
	var out := ""
	for label in node.find_children("*", "Label", true, false):
		out += (label as Label).text + "\n"
	return out


func _open() -> Control:
	var screen: Control = load(SceneRouter.SCREENS["leaderboard"]).instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	return screen


func test_time_left() -> void:
	assert_eq(LeagueView.time_text(90000), "1d 1h")
	assert_eq(LeagueView.time_text(3720), "1h 2m")
	assert_eq(LeagueView.time_text(20), "1 min")


func test_who_moves_as_things_stand() -> void:
	assert_eq(LeagueView.move_of({"place": 5, "points": 100}, 12, 1, DATA), 1)
	assert_eq(LeagueView.move_of({"place": 1, "points": 90}, 12, 1, DATA), 0, "too few points")
	assert_eq(LeagueView.move_of({"place": 10, "points": 90}, 12, 1, DATA), -1)
	assert_eq(LeagueView.move_of({"place": 9, "points": 90}, 9, 1, DATA), 0, "small group")
	assert_eq(LeagueView.move_of({"place": 12, "points": 10}, 12, 0, DATA), 0, "nothing below Bronze")
	assert_eq(LeagueView.move_of({"place": 1, "points": 900}, 12, 3, DATA), 0, "nothing above Diamond")


func test_ranks_screen_opens_on_the_league() -> void:
	var screen := await _open()
	var data := DATA.duplicate(true)
	data.entries = []
	screen.call("_on_message", data)
	assert_true(_texts(screen).contains("Silver League"))
	assert_true(_texts(screen).contains("Finish a quick online match"), "how to join")
	assert_true(_texts(screen).contains("600"), "this league's prizes")
	data.entries = [{"place": 1.0, "display_name": "Ana", "points": 300.0, "me": false}, {"place": 2.0, "display_name": "Me", "points": 40.0, "me": true}]
	screen.call("_on_message", data)
	assert_eq(screen.find_children("LeagueEntry*", "", true, false).size(), 2)
	assert_true(_texts(screen).contains("You are 2nd with 40 points. Win 60 more"), _texts(screen))
	screen.call("select_scope", "all")
	assert_false((screen.get("_league") as Control).visible)
	screen.call("select_scope", "league")
	data.signed_in = false
	data.entries = []
	screen.call("_on_message", data)
	assert_not_null((screen.get("_league") as Control).find_child("SignIn", true, false), "guests are asked to sign in")
	screen.call("_on_message", {"type": "ERROR", "reason": "UNKNOWN_COMMAND"})
	assert_eq(str(screen.get("scope")), "all", "an older server only has the leaderboard")
	screen.queue_free()
	await tree.process_frame


func test_result_popup() -> void:
	var up := LeagueView.result_popup({"tier": 0, "new_tier": 1, "place": 2, "players": 14, "coins": 150})
	tree.root.add_child(up)
	assert_true(_texts(up).contains("2nd of 14 in the Bronze League"))
	assert_true(_texts(up).contains("+150 coins"))
	assert_true(_texts(up).contains("up to the Silver League"))
	up.close()
	var down := LeagueView.result_popup({"tier": 2, "new_tier": 1, "place": 19, "players": 20, "coins": 0})
	tree.root.add_child(down)
	assert_false(_texts(down).contains("+0"))
	assert_true(_texts(down).contains("in the Silver League now"))
	down.close()
	assert_true(OnlineService.take_league_result().is_empty(), "nothing without a connection")
	await tree.process_frame


func test_home_shows_prize_coins_once_the_account_is_loaded() -> void:
	var tutorial := AppState.tutorial
	var prompt := AppState.daily_prompt_shown
	var coins := AppState.coins
	AppState.tutorial = AppState.Tutorial.DONE
	AppState.daily_prompt_shown = true
	var home: Control = load(SceneRouter.SCREENS["home"]).instantiate()
	tree.root.add_child(home)
	await tree.process_frame
	AppState.coins = 777
	home.call("_on_cloud_synced", true)
	assert_true(_texts(home.get("_coins_button")).contains("777"))
	home.queue_free()
	await tree.process_frame
	AppState.tutorial = tutorial
	AppState.daily_prompt_shown = prompt
	AppState.coins = coins
