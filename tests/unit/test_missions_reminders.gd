extends "res://tests/test_case.gd"
## Daily missions (scripts/core/missions.gd) and the phone's reminders (scripts/net/reminders.gd).

const RemindersScript := preload("res://scripts/net/reminders.gd")


## Stands in for the RsLudoReminders Android plugin.
class FakePlugin:
	extends Object
	signal permission_answered(allowed: bool)
	var is_allowed := false
	var planned: Array[Dictionary] = []

	func allowed() -> bool:
		return is_allowed

	func askPermission() -> void:
		permission_answered.emit(is_allowed)

	func cancelAll() -> void:
		planned.clear()

	func schedule(id: int, seconds: int, title: String, text: String) -> void:
		planned.append({"id": id, "seconds": seconds, "title": title, "text": text})


func _keep() -> Dictionary:
	var saved := {"profile": AppState.profile_cloud_data(), "config": AppState.match_config, "ranking": AppState.last_ranking.duplicate(), "online": AppState.last_match_online, "pending": AppState.last_match_pending}
	AppState._apply_rewards_data({})
	return saved


func _restore(saved: Dictionary) -> void:
	AppState._apply_rewards_data(saved.profile.rewards)
	AppState.games_played = int(saved.profile.games_played)
	AppState.games_won = int(saved.profile.games_won)
	AppState.match_history.assign(saved.profile.match_history)
	AppState.match_config = saved.config
	AppState.last_ranking = saved.ranking
	AppState.last_match_online = saved.online
	AppState.last_match_pending = saved.pending
	AppState.save_profile()


func test_every_day_has_three_different_missions() -> void:
	var seen := {}
	for day in range(20000, 20060):
		var missions := Missions.for_day(day)
		assert_eq(missions.size(), 3, "three a day")
		for mission in missions:
			assert_true(int(mission.target) > 0 and int(mission.coins) > 0, "%s can be done" % mission.id)
			seen[mission.id] = true
	assert_eq(seen.size(), Missions.GROUPS[0].size() + Missions.GROUPS[1].size() + Missions.GROUPS[2].size(), "all of them come up")
	assert_true(Missions.for_day(20001) != Missions.for_day(20002), "another day, other missions")


func test_missions_count_pay_once_and_start_again_the_next_day() -> void:
	var saved := _keep()
	var day := 20000
	var before := AppState.coins
	var total := 0
	for mission in Missions.for_day(day):
		assert_eq(AppState.claim_mission(mission.id, day), 0, "not done yet")
		AppState._count_mission(mission.stat, int(mission.target), day)
		total += int(mission.coins)
		assert_eq(AppState.claim_mission(mission.id, day), int(mission.coins), "pays its coins")
		assert_eq(AppState.claim_mission(mission.id, day), 0, "only once")
	assert_eq(AppState.claim_mission("all", day), Missions.ALL_DONE_COINS, "an extra for all three")
	assert_eq(AppState.claim_mission("all", day), 0, "only once too")
	assert_eq(AppState.coins, before + total + Missions.ALL_DONE_COINS, "the coins are added")
	var data := AppState._rewards_data()
	AppState._apply_rewards_data({})
	AppState._apply_rewards_data(JSON.parse_string(JSON.stringify(data)))
	assert_eq(AppState.claim_mission("all", day), 0, "still claimed after a restart")
	for mission in AppState.missions(day + 1):
		assert_true(not mission.claimed and int(mission.progress) == 0, "a new day starts at nothing")
	_restore(saved)


func test_captures_count_when_a_match_of_yours_is_finished() -> void:
	var saved := _keep()
	AppState.match_config = MatchConfig.create(ClassicMode.ID, 4, 3)
	AppState.last_match_online = false
	AppState.match_counts.clear()
	AppState.count_in_match("captures")
	AppState.count_in_match("captures")
	assert_eq(int(AppState.mission_counts.get("captures", 0)), 0, "not before the match ends")
	AppState.last_ranking = [0, 1, 2, 3] as Array[int]
	AppState.last_match_pending = true
	AppState.record_completed_match()
	assert_eq(int(AppState.mission_counts.get("captures", 0)), 2, "then they count")
	assert_eq(int(AppState.mission_counts.get("games", 0)), 1, "and so does the match")
	# Pass and play: nobody knows which player is you.
	AppState.match_config = MatchConfig.create(ClassicMode.ID, 4, 0)
	AppState.count_in_match("captures")
	AppState.last_match_pending = true
	AppState.record_completed_match()
	assert_eq(int(AppState.mission_counts.get("captures", 0)), 2, "captures do not count in pass and play")
	assert_true(AppState.match_counts.is_empty(), "and are not kept for the next match")
	_restore(saved)


func test_reminders_come_in_the_evening_one_a_day() -> void:
	var noon := 12 * 3600
	var late := 21 * 3600
	for case in [[noon, false, 0], [noon, true, 1], [late, false, 1], [17 * 3600, false, 1]]:
		var plan: Array = RemindersScript.plan(case[0], case[1], 100 if case[1] else 99, 3, 100)
		assert_eq(plan.size(), 3, "the next bonus, then after three and seven days")
		assert_eq(posmod(int(plan[0].seconds) + int(case[0]), 86400), 18 * 3600, "at six in the evening")
		assert_eq((int(plan[0].seconds) + int(case[0])) / 86400, case[2], "on the right day")
		assert_true(int(plan[0].seconds) >= 2 * 3600, "never right after playing")
		var ids := {}
		for item in plan:
			ids[item.id] = true
		assert_eq(ids.size(), 3, "each has its own number")
	var streak: Array = RemindersScript.plan(noon, true, 100, 3, 100)
	assert_true(str(streak[0].title).contains("3-day streak"), "names the streak")
	assert_true(str(streak[0].text).contains(str(Rewards.daily_coins(4))), "and tomorrow's coins")
	assert_false(str(streak[1].title).contains("streak"), "which is over after three days away")


func test_reminders_are_off_until_the_player_says_yes() -> void:
	var saved := _keep()
	var node := RemindersScript.new()
	node.set("_path", "user://reminders_test.cfg")
	assert_false(node.should_offer(), "never offered where the phone cannot show them")
	node.turn_on()
	assert_false(node.active(), "nothing happens without the Android app")
	node.asked = false
	var plugin := FakePlugin.new()
	node.use_plugin(plugin)
	assert_true(plugin.planned.is_empty(), "off at first")
	AppState.daily_streak = 1
	assert_false(node.should_offer(), "not on the first day")
	AppState.daily_streak = 2
	assert_true(node.should_offer(), "offered on the second")
	node.turn_on()
	await tree.process_frame
	assert_false(node.enabled, "Android said no")
	assert_false(node.should_offer(), "and is not asked again")
	plugin.is_allowed = true
	node.turn_on()
	await tree.process_frame
	assert_true(node.active(), "Android said yes")
	assert_eq(plugin.planned.size(), 3, "reminders are planned")
	node.refresh()
	assert_eq(plugin.planned.size(), 3, "planning again replaces them")
	node.turn_off()
	assert_true(plugin.planned.is_empty(), "turning them off forgets them")
	DirAccess.remove_absolute("user://reminders_test.cfg")
	node.free()
	plugin.free()
	_restore(saved)
