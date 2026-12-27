extends "res://tests/test_case.gd"
## Smoke tests: every script compiles and every screen builds without errors.

const SceneRouterScript := preload("res://scripts/autoload/scene_router.gd")


func test_all_scripts_compile() -> void:
	var paths := PackedStringArray()
	_collect_scripts("res://scripts", paths)
	assert_true(paths.size() >= 20, "found %d scripts" % paths.size())
	for path in paths:
		var script: Script = load(path)
		assert_true(script != null and script.can_instantiate(), "%s compiles" % path)


func test_every_screen_builds() -> void:
	AppState.match_config = MatchConfig.create(ClassicMode.ID, 4)
	for screen_id in SceneRouterScript.SCREENS:
		var path: String = SceneRouterScript.SCREENS[screen_id]
		var packed: PackedScene = load(path)
		assert_not_null(packed, "%s loads" % path)
		if packed == null:
			continue
		var screen := packed.instantiate()
		tree.root.add_child(screen)
		await tree.process_frame
		assert_true(screen is BaseScreen, "%s is a BaseScreen" % screen_id)
		assert_true(screen.get_child_count() >= 3, "%s built its layout" % screen_id)
		screen.queue_free()
		await tree.process_frame



func test_about_screen_is_registered_and_scrollable() -> void:
	assert_true(SceneRouterScript.SCREENS.has("about"), "about route is registered")
	var scene: PackedScene = load(SceneRouterScript.SCREENS["about"])
	assert_not_null(scene, "about scene loads")
	if scene == null:
		return
	var screen := scene.instantiate()
	screen.size = Vector2(1024, 768)
	tree.root.add_child(screen)
	await tree.process_frame
	var scroll: ScrollContainer = screen.get("_scroll")
	assert_not_null(scroll, "screen content is hosted in a scroll container")
	if scroll != null:
		assert_eq(scroll.horizontal_scroll_mode, ScrollContainer.SCROLL_MODE_DISABLED, "no horizontal clipping/scrolling")
		assert_eq(scroll.vertical_scroll_mode, ScrollContainer.SCROLL_MODE_AUTO, "vertical scrolling is available")
	var body: VBoxContainer = screen.get("content")
	assert_true(body.get_child_count() >= 7, "about page contains product information")
	screen.queue_free()
	await tree.process_frame


func test_home_has_about_button() -> void:
	var scene: PackedScene = load(SceneRouterScript.SCREENS["home"])
	var screen := scene.instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	var about_button := _find_button(screen, "About")
	assert_not_null(about_button, "home exposes an About button")
	screen.queue_free()
	await tree.process_frame



func test_phone_and_tablet_layouts_keep_actions_reachable() -> void:
	for viewport_size in [Vector2(390, 844), Vector2(768, 1024), Vector2(1024, 1366)]:
		AppState.match_config = MatchConfig.create(ClassicMode.ID, 4)
		var scene: PackedScene = load(SceneRouterScript.SCREENS["lobby"])
		var screen := scene.instantiate()
		tree.root.add_child(screen)
		screen.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
		screen.size = viewport_size
		await tree.process_frame
		screen.call("_fit_layout")
		var scroll: ScrollContainer = screen.get("_scroll")
		assert_not_null(scroll, "responsive screen has a scroll container")
		if scroll != null:
			assert_eq(scroll.horizontal_scroll_mode, ScrollContainer.SCROLL_MODE_DISABLED, "horizontal overflow is disabled at %s" % viewport_size)
			assert_true(scroll.size.x <= viewport_size.x, "content viewport stays within screen width")
		var start_button := _find_button(screen, "START MATCH")
		assert_not_null(start_button, "start action exists at %s" % viewport_size)
		if start_button != null:
			assert_true(start_button.custom_minimum_size.y <= 72.0, "primary action uses compact touch sizing")
		screen.queue_free()
		await tree.process_frame


func _find_button(node: Node, button_text: String) -> Button:
	if node is Button and (node as Button).text == button_text:
		return node as Button
	for child in node.get_children():
		var found := _find_button(child, button_text)
		if found != null:
			return found
	return null

func test_game_board_places_pawns_for_each_player() -> void:
	for count in [2, 3, 4]:
		AppState.match_config = MatchConfig.create(ClassicMode.ID, count)
		var game_scene: PackedScene = load(SceneRouterScript.SCREENS["game"])
		var screen := game_scene.instantiate()
		tree.root.add_child(screen)
		await tree.process_frame
		var board: BoardView = screen.get("board")
		assert_not_null(board, "game screen has a board")
		if board != null:
			assert_eq(board.pawn_count(), count * BoardLayout.PAWNS_PER_PLAYER, "%d-player pawn count" % count)
			assert_eq(board.active_seats, MatchConfig.seats_for_count(count), "active seats")
		assert_false(screen.call("is_paused"), "starts unpaused")
		screen.call("handle_back")
		assert_true(screen.call("is_paused"), "back button opens the pause menu")
		screen.call("handle_back")
		assert_false(screen.call("is_paused"), "back again resumes")
		screen.queue_free()
		await tree.process_frame


func _open_game(mode_id: String, count: int) -> Node:
	AppState.match_config = MatchConfig.create(mode_id, count)
	var game_scene: PackedScene = load(SceneRouterScript.SCREENS["game"])
	var screen := game_scene.instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	return screen


func _wait_seconds(seconds: float) -> void:
	await tree.create_timer(seconds).timeout


func test_rolling_a_six_starts_a_pawn_on_screen() -> void:
	var screen: Node = await _open_game(ClassicMode.ID, 4)
	var local_match: LocalMatch = screen.get("local_match")
	local_match.dice.queue_rolls([6] as Array[int])
	screen.call("_on_dice_pressed")
	# Four equal choices (all pawns in base): the screen moves one automatically.
	await _wait_seconds(2.5)
	var started := 0
	for pawn in BoardLayout.PAWNS_PER_PLAYER:
		if local_match.state.pawn_progress(0, pawn) == 0:
			started += 1
	assert_eq(started, 1, "one pawn left base")
	assert_eq(local_match.state.current_seat(), 0, "six gives another roll")
	assert_eq(local_match.state.phase, MatchState.Phase.AWAITING_ROLL)
	var board: BoardView = screen.get("board")
	var expected := board.grid_to_local(BoardLayout.progress_point(0, 0))
	var moved := 0
	for pawn in BoardLayout.PAWNS_PER_PLAYER:
		if board.pawn_node(0, pawn).position.distance_to(expected) < board.cell_size():
			moved += 1
	assert_eq(moved, 1, "the pawn is drawn on the start square")
	screen.queue_free()
	await tree.process_frame


func test_tapping_a_pawn_moves_it() -> void:
	var screen: Node = await _open_game(ClassicMode.ID, 2)
	var local_match: LocalMatch = screen.get("local_match")
	local_match.state.set_pawn_progress(0, 0, 5)
	local_match.state.set_pawn_progress(0, 1, 20)
	local_match.dice.queue_rolls([3] as Array[int])
	screen.call("_on_dice_pressed")
	await _wait_seconds(1.5)
	assert_eq(local_match.state.phase, MatchState.Phase.AWAITING_MOVE, "two different moves: player must choose")
	var board: BoardView = screen.get("board")
	assert_true(board.pawn_node(0, 1).highlighted, "movable pawn glows")
	assert_false(board.pawn_node(0, 2).highlighted, "pawn in base does not glow")
	board.pawn_tapped.emit(0, 1)
	await _wait_seconds(1.5)
	assert_eq(local_match.state.pawn_progress(0, 1), 23, "tapped pawn moved 3")
	assert_eq(local_match.state.pawn_progress(0, 0), 5, "other pawn stayed")
	assert_eq(local_match.state.current_seat(), 2, "turn passed")
	screen.queue_free()
	await tree.process_frame


func test_winning_shows_the_result_screen() -> void:
	var screen: Node = await _open_game(ClassicMode.ID, 2)
	var local_match: LocalMatch = screen.get("local_match")
	for pawn in 3:
		local_match.state.set_pawn_progress(0, pawn, BoardLayout.FINISH_PROGRESS)
	local_match.state.set_pawn_progress(0, 3, 55)
	local_match.dice.queue_rolls([1] as Array[int])
	SceneRouter.last_requested = ""
	screen.call("_on_dice_pressed")
	await _wait_seconds(4.5)
	assert_eq(local_match.state.phase, MatchState.Phase.GAME_OVER)
	assert_eq(AppState.last_ranking, [0, 2] as Array[int], "red first, yellow second")
	assert_eq(SceneRouter.last_requested, "result", "result screen requested")
	screen.queue_free()
	await tree.process_frame


func _open_snl(count: int, board_id: String) -> Node:
	AppState.match_config = MatchConfig.create(SnakesLaddersMode.ID, count)
	AppState.match_config.board_id = board_id
	var scene: PackedScene = load(SceneRouterScript.SCREENS["snl_game"])
	var screen := scene.instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	return screen


func test_snakes_and_ladders_screen_plays_a_ladder() -> void:
	var screen: Node = await _open_snl(2, "easy")
	var snl_match: SnlMatch = screen.get("snl_match")
	var board: SnlBoardView = screen.get("board")
	assert_eq(snl_match.board.id, "easy", "chosen board is used")
	assert_eq(board.pawn_count(), 2, "one pawn per player")
	snl_match.dice.queue_rolls([3] as Array[int])
	screen.call("_on_dice_pressed")
	await _wait_seconds(3.5)
	assert_eq(snl_match.state.position_of(0), 22, "rolled 3 onto the ladder 3 -> 22")
	assert_eq(snl_match.state.current_seat(), 2, "turn passed")
	var pawn_position := board.pawn_node(0).position
	assert_true(pawn_position.distance_to(board.square_center(22)) < board.cell_size(), "pawn drawn on 22")
	screen.queue_free()
	await tree.process_frame


func test_snakes_and_ladders_win_opens_results() -> void:
	var screen: Node = await _open_snl(2, "classic")
	var snl_match: SnlMatch = screen.get("snl_match")
	snl_match.state.set_position(0, 97)
	(screen.get("board") as SnlBoardView).sync(snl_match.state)
	snl_match.dice.queue_rolls([3] as Array[int])
	SceneRouter.last_requested = ""
	screen.call("_on_dice_pressed")
	await _wait_seconds(5.0)
	assert_eq(snl_match.state.phase, SnlState.Phase.GAME_OVER)
	assert_eq(AppState.last_ranking[0], 0, "red wins")
	assert_eq(SceneRouter.last_requested, "result")
	screen.queue_free()
	await tree.process_frame


func test_board_chooser_flips_and_selects() -> void:
	AppState.match_config = MatchConfig.create(SnakesLaddersMode.ID, 2)
	var scene: PackedScene = load(SceneRouterScript.SCREENS["board_select"])
	var screen := scene.instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	var first: SnlBoard = screen.call("current_board")
	screen.call("_step", 1)
	var second: SnlBoard = screen.call("current_board")
	assert_true(first.id != second.id, "right arrow shows the next board")
	screen.call("_step", -2)
	var last: SnlBoard = screen.call("current_board")
	assert_eq(last.id, SnlBoards.all()[4].id, "left from the first board wraps to the last")
	SceneRouter.last_requested = ""
	screen.call("_select")
	assert_eq(AppState.match_config.board_id, last.id, "selected board saved")
	assert_eq(SceneRouter.last_requested, "lobby")
	screen.queue_free()
	await tree.process_frame


func test_board_geometry_scales_with_size() -> void:
	var board := BoardView.new()
	board.size = Vector2(600, 900)
	assert_eq(board.cell_size(), 40.0, "cell size uses the shorter side")
	assert_eq(board.board_origin(), Vector2(0, 150), "board is centred vertically")
	assert_eq(board.grid_to_local(Vector2(15, 15)), Vector2(600, 750), "board corner")
	board.free()


func _collect_scripts(dir_path: String, out: PackedStringArray) -> void:
	for file in DirAccess.get_files_at(dir_path):
		if file.ends_with(".gd"):
			out.append(dir_path.path_join(file))
	for sub in DirAccess.get_directories_at(dir_path):
		_collect_scripts(dir_path.path_join(sub), out)


func test_core_app_routes_are_registered() -> void:
	for screen_id in ["profile", "settings", "rules", "history"]:
		assert_true(SceneRouterScript.SCREENS.has(screen_id), "%s route is registered" % screen_id)
		var packed: PackedScene = load(SceneRouterScript.SCREENS[screen_id])
		assert_not_null(packed, "%s scene loads" % screen_id)


func test_home_core_actions_open_real_screens() -> void:
	var packed: PackedScene = load(SceneRouterScript.SCREENS["home"])
	var screen := packed.instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	for label in ["History", "Rules", "About"]:
		var button := _find_button(screen, label)
		assert_not_null(button, "home has a working %s action" % label)
	for node_name in ["NavProfile", "Settings"]:
		assert_not_null(screen.find_child(node_name, true, false), "home has a working %s action" % node_name)
	screen.queue_free()
	await tree.process_frame


func test_online_account_and_tournament_screens_are_registered() -> void:
	for screen_id in ["online", "account", "tournaments"]:
		assert_true(SceneRouterScript.SCREENS.has(screen_id), "%s route is registered" % screen_id)


func test_online_screen_shows_room_without_errors() -> void:
	var scene: PackedScene = load(SceneRouterScript.SCREENS["online"])
	var screen := scene.instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	# A room update used to crash because the copy/leave buttons were never created.
	screen.call("_on_message", {"type": "ROOM_SNAPSHOT", "room": {"code": "ABCD1234", "status": "LOBBY", "host_id": "me", "player_count": 2, "players": [{"player_id": "me", "display_name": "Me", "seat": 0, "ready": true, "connected": true}, null]}})
	var copy_button: Button = screen.get("_copy_code_button")
	assert_not_null(copy_button, "copy-code button exists")
	assert_false(copy_button.disabled, "room code can be copied")
	assert_true((screen.get("_room_card") as Control).visible, "room card is shown")
	screen.call("_on_message", {"type": "LEFT_ROOM"})
	assert_false((screen.get("_room_card") as Control).visible, "room card hides after leaving")
	screen.queue_free()
	await tree.process_frame


func test_tournament_round_names() -> void:
	var script: GDScript = load("res://scripts/ui/screens/tournaments_screen.gd")
	assert_eq(script.round_name(2, 3), "Final", "last round is the final")
	assert_eq(script.round_name(1, 3), "Semi-finals", "second to last is the semi-finals")
	assert_eq(script.round_name(0, 4), "Round 1", "early rounds are numbered")


func test_tournament_screen_renders_a_bracket() -> void:
	var scene: PackedScene = load(SceneRouterScript.SCREENS["tournaments"])
	var screen := scene.instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	screen.call("_on_message", {"type": "TOURNAMENT_LIST", "tournaments": [{"tournament_id": "t1", "name": "Quick Cup #1", "status": "REGISTRATION", "capacity": 4, "entrant_count": 2, "registered": false, "starts_at": null, "champion_name": null}]})
	screen.call("_on_message", {"type": "TOURNAMENT_UPDATE", "tournament": {"tournament_id": "t1", "name": "Quick Cup #1", "status": "COMPLETED", "champion_name": "Ann", "runner_up_name": "Ben", "rounds": [[{"status": "COMPLETED", "result": "completed", "winner_name": "Ann", "players": [{"display_name": "Ann"}, {"display_name": "Cat"}]}, {"status": "COMPLETED", "result": "forfeit", "winner_name": "Ben", "players": [{"display_name": "Ben"}, {"display_name": "Dan"}]}], [{"status": "COMPLETED", "result": "completed", "winner_name": "Ann", "players": [{"display_name": "Ann"}, {"display_name": "Ben"}]}]]}})
	assert_true((screen.get("_detail_card") as Control).visible, "bracket card is shown")
	assert_true((screen.get("_detail_box") as Node).get_child_count() >= 6, "bracket lists rounds, matches and champion")
	screen.queue_free()
	await tree.process_frame


func test_account_screen_offers_social_sign_in() -> void:
	var scene: PackedScene = load(SceneRouterScript.SCREENS["account"])
	var screen := scene.instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	var social: Button = screen.get("_social_button")
	assert_not_null(social, "Continue with Google button exists")
	assert_true(social.disabled, "disabled until a server with Google sign-in is connected")
	assert_false((screen.get("_social_pending") as Control).visible, "no pending sign-in by default")
	var script: GDScript = load("res://scripts/ui/screens/account_screen.gd")
	assert_eq(script.providers_phrase(["google"]), "Google")
	assert_eq(script.providers_phrase(["google", "facebook", "phone"]), "Google, Facebook or Phone")
	screen.queue_free()
	await tree.process_frame


func test_offline_match_is_saved_and_continues_from_home() -> void:
	var previous := AppState.saved_match
	var screen: Node = await _open_game(ClassicMode.ID, 2)
	var local_match: LocalMatch = screen.get("local_match")
	local_match.dice.queue_rolls([6, 4] as Array[int])
	screen.call("_on_dice_pressed")
	await _wait_seconds(2.5)
	screen.call("_on_dice_pressed")
	await _wait_seconds(2.5)
	assert_eq(local_match.state.pawn_progress(0, 0), 4, "six brought a pawn out, then it moved 4")
	assert_true(AppState.has_saved_match(), "match saved after the turn")
	assert_eq(int(AppState.saved_match["state"]["progress"]["0"][0]), 4, "saved position")
	screen.queue_free()
	await tree.process_frame

	# The home screen offers to continue, and the board opens where it was left.
	var home: Node = load(SceneRouterScript.SCREENS["home"]).instantiate()
	tree.root.add_child(home)
	await tree.process_frame
	var resume := _find_button(home, "CONTINUE")
	assert_not_null(resume, "home shows Continue for the saved match")
	SceneRouter.last_requested = ""
	if resume != null:
		resume.pressed.emit()
	assert_eq(SceneRouter.last_requested, "game", "continue opens the board")
	home.queue_free()
	await tree.process_frame
	var game: Node = load(SceneRouterScript.SCREENS["game"]).instantiate()
	tree.root.add_child(game)
	await tree.process_frame
	var restored: LocalMatch = game.get("local_match")
	assert_eq(restored.state.pawn_progress(0, 0), 4, "pawn is where it was left")
	assert_true(AppState.resume_match.is_empty(), "resume data is used once")
	# Finishing the match clears the save.
	for pawn in 4:
		restored.state.set_pawn_progress(0, pawn, BoardLayout.FINISH_PROGRESS)
	restored.state.phase = MatchState.Phase.GAME_OVER
	game.call("_autosave")
	assert_false(AppState.has_saved_match(), "a finished match cannot be continued")
	game.queue_free()
	await tree.process_frame
	AppState.saved_match = previous


func test_reload_mid_game_reopens_the_match() -> void:
	var previous := AppState.saved_match
	var screen: Node = await _open_game(ClassicMode.ID, 2)
	var local_match: LocalMatch = screen.get("local_match")
	local_match.state.set_pawn_progress(0, 0, 9)
	screen.call("_autosave")
	assert_true(FileAccess.file_exists(AppState.MATCH_OPEN_PATH), "the open match is remembered")
	# A page reload never closes the board: simulate start-up with the mark still there.
	AppState.interrupted_match = true
	SceneRouter.last_requested = ""
	assert_true(AppState.resume_interrupted_match(), "match reopened at start-up")
	assert_eq(SceneRouter.last_requested, "game", "straight back to the board")
	assert_eq(int(AppState.resume_match["state"]["progress"]["0"][0]), 9, "where it was saved")
	AppState.resume_match = {}
	screen.queue_free()
	await tree.process_frame
	assert_false(FileAccess.file_exists(AppState.MATCH_OPEN_PATH), "leaving the board normally clears the mark")
	AppState.interrupted_match = false
	assert_false(AppState.resume_interrupted_match(), "no reopen after a normal exit")
	AppState.saved_match = previous


func test_menu_button_pauses_without_a_back_button() -> void:
	var screen: Node = await _open_game(ClassicMode.ID, 2)
	var menu: Button = screen.get("_menu_button")
	assert_not_null(menu, "board has a menu button")
	if menu != null:
		menu.pressed.emit()
		assert_true(screen.call("is_paused"), "menu button opens the pause menu")
		assert_not_null(_find_button(screen, "Save and Quit"), "pause menu offers a way out")
		menu.pressed.emit()
		assert_false(screen.call("is_paused"), "pressing it again resumes")
	screen.queue_free()
	await tree.process_frame


func test_online_server_address_is_built_in() -> void:
	var url := str(ProjectSettings.get_setting("rsludo/online/server_url", ""))
	assert_true(url.begins_with("wss://"), "the game ships with a secure online server address, got <%s>" % url)


func test_online_opens_on_sign_in_until_guest_is_chosen() -> void:
	var saved_url := str(OnlineService.get("_server_url"))
	OnlineService.set("_server_url", "wss://example.invalid")
	OnlineService.guest_chosen = false
	assert_true(OnlineService.wants_sign_in_first(), "a signed-out visitor starts on sign-in")
	OnlineService.guest_chosen = true
	assert_false(OnlineService.wants_sign_in_first(), "choosing guest play skips sign-in")
	OnlineService.guest_chosen = false
	OnlineService.account = {"account_id": "a1"}
	assert_false(OnlineService.wants_sign_in_first(), "signed-in players go straight online")
	OnlineService.account = {}
	OnlineService.set("_server_url", "")
	assert_false(OnlineService.wants_sign_in_first(), "without a server the online screen asks for one")
	OnlineService.set("_server_url", saved_url)


func test_built_in_server_address_is_not_shown() -> void:
	var script: GDScript = load("res://scripts/ui/screens/online_screen.gd")
	var built_in := OnlineService.built_in_server_url()
	assert_false(script.shows_server_field(built_in, built_in), "players are not asked for the built-in address")
	assert_true(script.shows_server_field("", ""), "builds without an address ask for one")
	assert_true(script.shows_server_field("wss://my.test", built_in), "a typed address stays editable")


func test_android_builds_may_use_the_internet() -> void:
	# Without this permission Android blocks every connection, so online play,
	# sign-in and cloud saves fail on phones while the web version works.
	var cfg := ConfigFile.new()
	assert_eq(cfg.load("res://export_presets.cfg"), OK, "export presets load")
	var android := 0
	for i in range(10):
		var section := "preset.%d" % i
		if not cfg.has_section(section) or str(cfg.get_value(section, "platform", "")) != "Android":
			continue
		android += 1
		assert_true(bool(cfg.get_value(section + ".options", "permissions/internet", false)), "%s asks for internet access" % cfg.get_value(section, "name", section))
	assert_true(android >= 2, "found the Android presets")


func test_reconnect_waits_grow_and_never_stop() -> void:
	var service: GDScript = load("res://scripts/net/online_service.gd")
	assert_eq(service.retry_delay_ms(1), 1000, "first retry after a second")
	assert_eq(service.retry_delay_ms(3), 4000)
	assert_eq(service.retry_delay_ms(50), 15000, "later retries every 15 seconds")


func test_random_search_shows_players_found() -> void:
	var screen: GDScript = load("res://scripts/ui/screens/online_screen.gd")
	var text: String = screen.searching_text({"player_count": 4, "players": [{"player_id": "a"}, {"player_id": "b"}, null, null]})
	assert_true(text.begins_with("Searching for players: 2 of 4 found"), text)
	assert_false(text.contains("bots"), "no bot line from servers without bots")


func test_random_search_says_when_bots_fill_the_seats() -> void:
	var screen: GDScript = load("res://scripts/ui/screens/online_screen.gd")
	var room := {"player_count": 2, "quick": true, "bot_fill_ms": 20000, "players": [{"player_id": "a"}, null]}
	var text: String = screen.searching_text(room)
	assert_true(text.begins_with("Searching for players: 1 of 2 found"), text)
	assert_true(text.ends_with("If nobody else joins within 20 seconds, bots take the empty seats."), text)
	room["bot_fill_ms"] = 0
	assert_false(screen.searching_text(room).contains("bots"), "no line when the server has bots off")


func test_turn_timer_ring_counts_down_and_turns_red() -> void:
	var ring_script: GDScript = load("res://scripts/ui/turn_timer_ring.gd")
	var ring: Control = ring_script.new()
	ring.call("set_time", 7000, 10000)
	assert_true(ring.visible, "the ring shows while a timer runs")
	assert_eq(ring.get("seconds_left"), 7, "seconds left")
	assert_true(absf(float(ring.get("fraction")) - 0.7) < 0.001, "the ring is 70% full")
	assert_false(ring.call("is_urgent"), "not urgent with 7 seconds left")
	ring.call("set_time", 2500, 10000)
	assert_eq(ring.get("seconds_left"), 3, "seconds round up")
	assert_true(ring.call("is_urgent"), "the last seconds are urgent")
	assert_eq(ring.call("ring_color"), ring_script.URGENT_COLOR, "red for the last seconds")
	ring.call("set_time", 0, 0)
	assert_false(ring.visible, "no timer, no ring")
	ring.free()


func test_online_countdown_text() -> void:
	var script: GDScript = load("res://scripts/ui/screens/game_screen.gd")
	assert_eq(script.countdown_text(true, false, 7, "Bob"), "Roll within 7s or the dice rolls for you")
	assert_eq(script.countdown_text(true, true, 12, "Bob"), "Pick a pawn within 12s or one moves for you")
	assert_eq(script.countdown_text(false, false, 4, "Bob"), "Bob has 4s to roll")
	assert_eq(script.countdown_text(false, true, 9, "Bob"), "Bob has 9s to move")


func test_online_match_shows_the_turn_countdown_and_cannot_be_paused() -> void:
	AppState.match_config = MatchConfig.create(ClassicMode.ID, 2)
	var seats: Array = MatchConfig.seats_for_count(2)
	var progress := {}
	for seat in seats:
		progress[str(seat)] = [-1, -1, -1, -1]
	OnlineService.active_match = true
	OnlineService.local_seat = int(seats[0])
	OnlineService.room_snapshot = {
		"status": "PLAYING", "player_count": 2, "turn_ms_left": 11000, "turn_timeout_ms": 10000,
		"state": {"seats": seats, "progress": progress, "turn_index": 0, "phase": 0, "last_roll": 0, "consecutive_sixes": 0, "finish_order": [], "forfeited": [], "sequence": 0},
	}
	var screen: Node = load(SceneRouterScript.SCREENS["game"]).instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	await tree.process_frame
	var shown: int = screen.call("turn_ms_shown")
	assert_true(shown > 9000 and shown <= 10000, "the countdown never shows more than the 10 seconds to roll, got %d" % shown)
	var ring: Control = screen.get("_timer_ring")
	assert_not_null(ring, "online matches have a countdown ring around the dice")
	if ring != null:
		assert_true(ring.visible, "the ring is showing")
		assert_eq(ring.get("seconds_left"), 10, "ring shows 10 seconds")
	var label: Label = screen.get("_timer_label")
	assert_true(label != null and label.text.begins_with("Roll within"), "the countdown line tells you to roll, got <%s>" % (label.text if label != null else "none"))
	screen.call("handle_back")
	assert_true(screen.call("is_paused"), "the menu opens")
	var menu_label: Label = screen.get("_menu_timer_label")
	assert_not_null(menu_label, "the online menu repeats the countdown")
	var board: Node = screen.get("board")
	assert_true(board.process_mode != Node.PROCESS_MODE_DISABLED, "opening the menu does not freeze an online match")
	screen.call("handle_back")
	screen.queue_free()
	await tree.process_frame
	OnlineService.active_match = false
	OnlineService.local_seat = -1
	OnlineService.room_snapshot = {}
	AppState.match_config = MatchConfig.create(ClassicMode.ID, 4)


func test_sign_in_page_hands_the_player_back_to_the_app() -> void:
	assert_eq(SignInWindow.with_app_return("https://x.dev/auth/start?state=ab"), "https://x.dev/auth/start?state=ab&return=app")
	assert_eq(SignInWindow.with_app_return("https://x.dev/auth/start?state=ab&return=app"), "https://x.dev/auth/start?state=ab&return=app", "added once")
	var filter := InviteLink.android_intent_filter()
	assert_true(filter.contains("android:host=\"signin\""), "the app opens rsludo://signin")
	assert_true(filter.contains("android:host=\"join\""), "the app still opens invite links")


func test_email_sign_in_is_one_step() -> void:
	var scene: PackedScene = load(SceneRouterScript.SCREENS["account"])
	var screen := scene.instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	assert_not_null(_find_button(screen, "CONTINUE WITH EMAIL"), "one button signs in or signs up")
	assert_true(_find_button(screen, "CREATE ACCOUNT") == null, "no separate create-account step")
	screen.queue_free()
	await tree.process_frame
