extends "res://tests/test_case.gd"
## The first-match lesson: the scripted match itself, its reward and when it is offered.

const TutorialScreen := preload("res://scripts/ui/screens/tutorial_screen.gd")


func _saved() -> Dictionary:
	return {"tutorial": AppState.tutorial, "coins": AppState.coins, "name": AppState.guest_name, "games": AppState.games_played, "history": AppState.match_history.duplicate(),
		"match": AppState.saved_match, "config": AppState.match_config, "prompt": AppState.daily_prompt_shown, "last": AppState.daily_last_day, "at": AppState.profile_saved_at}


func _restore(s: Dictionary) -> void:
	AppState.tutorial = s.tutorial
	AppState.coins = s.coins
	AppState.guest_name = s.name
	AppState.games_played = s.games
	AppState.match_history = s.history
	AppState.saved_match = s.match
	AppState.match_config = s.config
	AppState.daily_prompt_shown = s.prompt
	AppState.daily_last_day = s.last
	AppState.profile_saved_at = s.at
	AppState.save_profile()


func _open(id: String) -> Control:
	var screen: Control = load(SceneRouter.SCREENS[id]).instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	return screen


func _new_player() -> void:
	AppState.guest_name = "Guest 1"
	AppState.games_played = 0
	AppState.match_history.clear()
	AppState.saved_match = {}
	AppState.tutorial = AppState.Tutorial.NEW


func test_the_script_teaches_what_it_says() -> void:
	var config := MatchConfig.create(ClassicMode.ID, 2, 1)
	var lesson := LocalMatch.new(config)
	lesson.dice.queue_rolls(TutorialScreen.ROLLS)
	lesson.state.set_pawn_progress(TutorialScreen.BUDDY, 0, TutorialScreen.BUDDY_START)
	var seen: Array = []
	for i in TutorialScreen.ROLLS.size() - 1:
		seen.append_array(lesson.roll())
		var moves := lesson.legal_moves()
		if not moves.is_empty():
			seen.append_array(lesson.move(moves[0]))
	var types := seen.map(func(e: GameEvent) -> int: return e.type)
	assert_eq(types.count(GameEvent.Type.PAWN_CAPTURED), 1, "one capture")
	assert_eq(types.count(GameEvent.Type.NO_MOVES), 1, "Buddy is stuck once")
	assert_eq(lesson.state.pawn_progress(TutorialScreen.YOU, 0), BoardLayout.STAR_OFFSET, "you end on the star")
	assert_eq(lesson.state.current_seat(), TutorialScreen.YOU, "your turn for the last step")


func test_playing_the_lesson() -> void:
	var saved := _saved()
	_new_player()
	var waiting := {"mode": "kept"}
	AppState.saved_match = waiting
	AppState.coins = 5
	var speed := Engine.time_scale
	Engine.time_scale = 12.0
	var screen := await _open("tutorial")
	assert_false(FileAccess.file_exists(AppState.MATCH_OPEN_PATH), "a restart does not come back here")
	var started := Time.get_ticks_msec()
	while screen.find_child("LessonDone", true, false) == null and Time.get_ticks_msec() - started < 15000:
		var state: MatchState = screen.local_match.state
		if not screen.get("_busy") and state.current_seat() == TutorialScreen.YOU and state.phase != MatchState.Phase.GAME_OVER:
			assert_true((screen.get("_pointer") as Control).visible, "the arrow shows what to tap")
			assert_eq((screen.get("_hint_label") as Label).text, TutorialScreen.STEPS[screen.step][0 if state.phase == MatchState.Phase.AWAITING_ROLL else 1])
			if state.phase == MatchState.Phase.AWAITING_ROLL:
				screen.call("_on_dice_pressed")
			else:
				screen.call("_on_pawn_tapped", TutorialScreen.YOU, 0)
		await tree.process_frame
	Engine.time_scale = speed
	assert_eq(screen.step, TutorialScreen.STEPS.size(), "every step was played")
	assert_eq(screen.captures_played, 1)
	assert_not_null(screen.find_child("PlayMatch", true, false), "offers a real match")
	assert_eq(AppState.tutorial, AppState.Tutorial.DONE)
	assert_eq(AppState.coins, 5 + Rewards.TUTORIAL_COINS)
	assert_eq(AppState.finish_tutorial(), 0, "paid once")
	assert_eq(AppState.games_played, 0, "not counted as a match")
	assert_eq(AppState.saved_match, waiting, "a match waiting to be continued is untouched")
	(screen.find_child("Home", true, false) as Button).pressed.emit()
	assert_eq(SceneRouter.last_requested, "home")
	screen.queue_free()
	await tree.process_frame
	_restore(saved)


func test_leaving_asks_first() -> void:
	var saved := _saved()
	_new_player()
	var screen := await _open("tutorial")
	(screen.find_child("SkipLesson", true, false) as Button).pressed.emit()
	assert_not_null(screen.find_child("KeepLearning", true, false))
	(screen.find_child("LeaveNow", true, false) as Button).pressed.emit()
	assert_eq(AppState.tutorial, AppState.Tutorial.SKIPPED)
	assert_eq(SceneRouter.last_requested, "home")
	screen.queue_free()
	await tree.process_frame
	_restore(saved)


func test_home_offers_it_once_before_the_daily_bonus() -> void:
	var saved := _saved()
	_new_player()
	AppState.daily_prompt_shown = false
	AppState.daily_last_day = -1
	var home := await _open("home")
	assert_not_null(home.find_child("TutorialOffer", true, false))
	assert_true(home.find_child("ClaimDaily", true, false) == null, "one popup at a time")
	(home.find_child("SkipLesson", true, false) as Button).pressed.emit()
	await tree.process_frame
	assert_not_null(home.find_child("ClaimDaily", true, false), "then the daily bonus")
	home.queue_free()
	home = await _open("home")
	assert_true(home.find_child("TutorialOffer", true, false) == null, "not asked again")
	home.queue_free()
	AppState.tutorial = AppState.Tutorial.NEW
	AppState.games_played = 3
	assert_false(AppState.should_offer_tutorial(), "nor anyone who has played")
	await tree.process_frame
	_restore(saved)


func test_lesson_coins_never_replace_an_account_with_matches() -> void:
	var saved := _saved()
	var all := AppState.call("_rewards_data") as Dictionary
	_new_player()
	AppState.coins = 0
	AppState.finish_tutorial()
	assert_true(AppState.merge_cloud_profile({"saved_at": 10.0, "games_played": 40, "games_won": 9, "rewards": {"coins": 9000}}), "the older account wins")
	assert_eq(AppState.coins, 9000)
	assert_eq(AppState.games_played, 40)
	assert_eq(AppState.tutorial, AppState.Tutorial.DONE, "still finished")
	AppState.call("_apply_rewards_data", all)
	_restore(saved)
