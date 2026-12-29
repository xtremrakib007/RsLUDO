extends "res://tests/test_case.gd"
## Live settings: what the admin changes for every player without an app update.

const Live := preload("res://scripts/autoload/live_settings.gd")
const TEST_PATH := "user://live_settings_test.json"


## Runs with the real autoload on a test file, and puts the app's own values back.
func _begin() -> void:
	LiveSettings.set("_path", TEST_PATH)
	LiveSettings.apply({})


func _finish() -> void:
	LiveSettings.apply({})
	LiveSettings.update_prompt_shown = false
	DirAccess.remove_absolute(TEST_PATH)
	LiveSettings.set("_path", Live.PATH)


func _now() -> int:
	return int(Time.get_unix_time_from_system())


func test_the_address_comes_from_the_server() -> void:
	assert_eq(Live.settings_url("wss://a.example.com"), "https://a.example.com/settings")
	assert_eq(Live.settings_url("wss://a.example.com/x"), "https://a.example.com/settings")
	assert_eq(Live.settings_url("ws://127.0.0.1:8787"), "http://127.0.0.1:8787/settings")
	assert_eq(Live.settings_url(""), "")


func test_nothing_set_means_the_built_in_game() -> void:
	_begin()
	assert_eq(LiveSettings.coin_factor(), 1)
	assert_true(LiveSettings.slides().is_empty())
	assert_eq(Rewards.daily_coins(7), 300)
	assert_eq(Missions.factor, 1)
	assert_false(LiveSettings.is_off("voice"))
	assert_false(LiveSettings.should_offer_update())
	_finish()


func test_strange_values_are_left_out() -> void:
	_begin()
	for value in [null, "x", 5, [1], {"message": "hi", "events": [1], "daily": "x", "off": 3, "extra_coins": {"factor": "9"}}]:
		LiveSettings.apply(value)
	assert_eq(LiveSettings.coin_factor(), 1)
	var week := Rewards.week_of(Rewards.today())
	LiveSettings.apply({
		"extra_coins": {"factor": 500, "until": _now() + 100}, "mission_factor": 99, "daily": [0, -5, 1e9, "x", null, 50, 60],
		"events": {str(week): {"title": "X", "stat": "coins", "target": 1, "coins": 5}, "abc": {"title": "Y", "stat": "wins", "target": 1, "coins": 5}},
	})
	assert_eq(LiveSettings.coin_factor(), 3, "never more than three times")
	assert_eq(Missions.factor, 3)
	assert_eq(Rewards.daily_table, [1, 1, 2000, 1, 1, 50, 60])
	assert_true(Rewards.live_events.is_empty(), "unknown goals and weeks are ignored")
	_finish()


func test_message_and_extra_coins_end_on_time_even_with_a_wrong_clock() -> void:
	_begin()
	# The server's clock is a day ahead of this device: one hour is left, not 25.
	var server_now := _now() + 86400
	LiveSettings.apply({"now": server_now, "message": {"title": "Eid Mubarak", "text": "Double coins!", "until": server_now + 3600}, "extra_coins": {"factor": 2, "until": server_now + 3600}})
	assert_eq(LiveSettings.coin_factor(), 2)
	assert_true(absi(int(LiveSettings.message().until) - _now() - 3600) <= 2)
	var slides: Array = LiveSettings.slides()
	assert_eq(slides.size(), 2)
	assert_eq(slides[0].title, "Eid Mubarak")
	assert_true(str(slides[1].text).ends_with("1 hour left."), str(slides[1].text))
	LiveSettings.apply({"now": server_now, "message": {"title": "Old", "text": "x", "until": server_now - 1}, "extra_coins": {"factor": 2, "until": server_now - 1}})
	assert_true(LiveSettings.slides().is_empty(), "over")
	assert_eq(LiveSettings.coin_factor(), 1)
	_finish()


func test_settings_are_kept_on_the_device() -> void:
	_begin()
	var week := Rewards.week_of(Rewards.today())
	LiveSettings.apply({"now": _now(), "mission_factor": 2, "off": ["voice"], "daily": [60, 80, 100, 130, 160, 220, 400], "extra_coins": {"factor": 2, "until": _now() + 7200},
		"events": {str(week): {"title": "Win Week", "stat": "wins", "target": 1, "coins": 500}}})
	var again := Live.new()
	again.set("_path", TEST_PATH)
	again.apply(JSON.parse_string(FileAccess.get_file_as_string(TEST_PATH)), false)
	assert_eq(again.settings, LiveSettings.settings, "read back the same")
	again.free()
	_finish()


func test_the_admins_challenge_replaces_the_weeks_own() -> void:
	_begin()
	var saved := AppState.call("_rewards_data") as Dictionary
	var day := Rewards.today()
	var week := Rewards.week_of(day)
	var own: Dictionary = Rewards.event_for_week(week)
	AppState.event_week = week
	AppState.event_progress = int(own.target)
	AppState.event_claimed = true
	AppState.event_id = ""
	assert_true(bool(AppState.current_event(day).claimed), "a save from an older version still counts")
	LiveSettings.apply({"events": {str(week): {"title": "Online Party", "stat": "games_online", "target": 2, "coins": 700}}})
	var info: Dictionary = AppState.current_event(day)
	assert_eq(info.event.title, "Online Party")
	assert_eq(info.event.text, "Finish 2 online matches")
	assert_eq(info.progress, 0, "a new challenge starts at zero")
	assert_false(bool(info.claimed))
	AppState.call("_count_event", "games_online")
	assert_false(AppState.can_claim_event(day))
	AppState.call("_count_event", "games_online")
	assert_true(AppState.can_claim_event(day))
	var before := AppState.coins
	assert_eq(AppState.claim_event(day), 700)
	assert_eq(AppState.coins, before + 700)
	assert_eq(AppState.claim_event(day), 0, "once")
	var kept := AppState.call("_rewards_data") as Dictionary
	AppState.call("_apply_rewards_data", JSON.parse_string(JSON.stringify(kept)))
	assert_true(bool(AppState.current_event(day).claimed), "saved with the profile")
	AppState.call("_apply_rewards_data", saved)
	AppState.call("_save_profile", false)
	_finish()


func test_daily_bonus_and_mission_coins_follow_the_settings() -> void:
	_begin()
	var normal := int(Missions.for_day(3)[0].coins)
	LiveSettings.apply({"mission_factor": 2, "daily": [60, 80, 100, 130, 160, 220, 400]})
	assert_eq(int(Missions.for_day(3)[0].coins), normal * 2)
	assert_eq(int(AppState.missions(3).back().coins), Missions.ALL_DONE_COINS * 2)
	assert_eq(Rewards.daily_coins(7), 400)
	LiveSettings.apply({})
	assert_eq(int(Missions.for_day(3)[0].coins), normal, "the game's own amounts were not changed")
	assert_eq(Rewards.daily_coins(7), 300)
	_finish()


func test_old_play_versions_are_asked_to_update_once() -> void:
	_begin()
	LiveSettings.apply({"newest_build": 1510})
	assert_false(LiveSettings.should_offer_update(), "not in the web or test version")
	ProjectSettings.set_setting(Live.BUILD_SETTING, 1505)
	assert_true(LiveSettings.should_offer_update())
	var popup: PopupCard = LiveSettings.update_popup()
	tree.root.add_child(popup)
	assert_not_null(popup.find_child("Update", true, false))
	assert_not_null(popup.find_child("Later", true, false), "the game can be played without it")
	assert_false(LiveSettings.should_offer_update(), "once per launch")
	popup.close()
	LiveSettings.update_prompt_shown = false
	ProjectSettings.set_setting(Live.BUILD_SETTING, 1510)
	assert_false(LiveSettings.should_offer_update(), "up to date")
	ProjectSettings.set_setting(Live.BUILD_SETTING, null)
	await tree.process_frame
	_finish()


func test_home_shows_changes_at_once() -> void:
	_begin()
	var home: Control = load("res://scenes/screens/home.tscn").instantiate()
	tree.root.add_child(home)
	await tree.process_frame
	var before: int = (home.get("_carousel") as HomeCarousel).slides.size()
	LiveSettings.apply({"now": _now(), "message": {"title": "Hello", "text": "World", "until": _now() + 3600}})
	var carousel: HomeCarousel = home.get("_carousel")
	assert_eq(carousel.slides.size(), before + 1)
	assert_eq(carousel.slides[0].title, "Hello")
	assert_eq(carousel.get_index(), 1, "in the same place")
	home.queue_free()
	await tree.process_frame
	_finish()


func test_admin_panel_shows_and_checks_the_settings() -> void:
	_begin()
	var panel := LivePanel.new()
	tree.root.add_child(panel)
	for part in ["_message_title", "_event_goal", "_build"]:
		assert_not_null(panel.get(part), part)
	assert_eq((panel.get("_daily") as Array).size(), 7)
	assert_not_null(panel.find_child("Switch_voice", true, false))
	panel.call("_save_message", 1)
	assert_true((panel.get("_status") as Label).text.begins_with("Write a title"))
	(panel.get("_event_target") as LineEdit).text = "0"
	panel.call("_save_event", 1)
	assert_true((panel.get("_status") as Label).text.begins_with("Write a title, how many"))
	((panel.get("_daily") as Array)[2] as LineEdit).text = "ten"
	panel.call("_save_daily")
	assert_true((panel.get("_status") as Label).text.begins_with("Daily bonuses"))
	((panel.get("_daily") as Array)[2] as LineEdit).text = "10"
	panel.call("_save_daily")
	assert_true((panel.get("_status") as Label).text.begins_with("Sign in"), "only the admin can save")
	LiveSettings.apply({"off": ["voice"]})
	panel.rebuild()
	assert_eq((panel.find_child("Switch_voice", true, false) as Button).text, "OFF")
	panel.queue_free()
	await tree.process_frame
	_finish()
