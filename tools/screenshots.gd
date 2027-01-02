extends Node
## Renders key screens to PNG files for visual review (needs a real renderer, not --headless).
##   xvfb-run godot --path . res://tools/screenshots.tscn
## Images are written to the folder in the SCREENSHOT_DIR environment variable (default user://screenshots).

const SceneRouterScript := preload("res://scripts/autoload/scene_router.gd")


func _ready() -> void:
	# Wait until the scene tree has finished starting before adding screens.
	await get_tree().process_frame
	SceneRouter.navigation_enabled = false
	if not OS.get_environment("SCREENSHOT_LANG").is_empty():
		Language.use(OS.get_environment("SCREENSHOT_LANG"))
	var out_dir := OS.get_environment("SCREENSHOT_DIR")
	if out_dir.is_empty():
		out_dir = OS.get_user_data_dir().path_join("screenshots")
	DirAccess.make_dir_recursive_absolute(out_dir)
	AppState.guest_name = "Guest 0427"
	AppState.tutorial = AppState.Tutorial.NEW
	await _shot("home", out_dir, func() -> void: pass, "home_new_player")
	await _shot("tutorial", out_dir, func() -> void: pass, "tutorial_start")
	AppState.tutorial = AppState.Tutorial.SKIPPED

	AppState.daily_prompt_shown = true
	await _shot("home", out_dir, func() -> void: pass)
	await _shot("home", out_dir, func() -> void: _current.call("show_daily_bonus"), "home_daily_bonus")
	# The play-mode picker for each way to play.
	AppState.pending_play = {"kind": PlayChoices.ONLINE, "count": 4}
	await _shot("play", out_dir, func() -> void: pass, "play_online")
	AppState.pending_play = {"kind": PlayChoices.FRIENDS, "count": 4}
	await _shot("play", out_dir, func() -> void: _current.call("pick_variation", PlayChoices.QUICK), "play_friends")
	AppState.pending_play = {"kind": PlayChoices.OFFLINE, "count": 4, "variation": PlayChoices.SNAKE}
	await _shot("play", out_dir, func() -> void: pass, "play_pass_and_play")
	AppState.pending_play = {}
	await _shot("rewards", out_dir, func() -> void: pass)
	await _shot("settings", out_dir, func() -> void: pass)
	await _shot("rules", out_dir, func() -> void: pass)
	await _shot("licenses", out_dir, func() -> void: _current.call("toggle", "Godot Engine"))
	await _shot("events", out_dir, func() -> void: pass)
	AppState.pending_mode_id = SnakesLaddersMode.ID
	await _shot("player_select", out_dir, func() -> void: pass)
	AppState.match_config = MatchConfig.create(SnakesLaddersMode.ID, 4)
	await _shot("board_select", out_dir, func() -> void: pass)
	AppState.match_config.board_id = "classic"
	await _shot("lobby", out_dir, func() -> void: pass)
	await _shot("snl_game", out_dir, _setup_snl, "snl_game_4p")
	AppState.match_config = MatchConfig.create(ClassicMode.ID, 4)
	await _shot("game", out_dir, _setup_midgame, "game_classic_4p")
	AppState.match_config = MatchConfig.create(ClassicMode.ID, 2)
	await _shot("game", out_dir, _setup_choice, "game_classic_2p_choice")
	AppState.match_config = MatchConfig.create(ClassicMode.ID, 4)
	await _shot("game", out_dir, func() -> void: _current.call("_start_dice_pulse"), "game_dice_ready", 0, 0.8)
	AppState.match_config = MatchConfig.create(ClassicMode.ID, 4)
	await _shot("game", out_dir, func() -> void: _current.call("_animate_dice", 6), "game_dice_six", 0, 1.02)
	AppState.match_config = MatchConfig.create(ClassicMode.ID, 4)
	_capture_style = CaptureAnimator.Style.SNIPER
	await _shot("game", out_dir, _setup_capture, "capture_sniper", 0, 1.36)
	AppState.match_config = MatchConfig.create(ClassicMode.ID, 4)
	_capture_style = CaptureAnimator.Style.KICK
	await _shot("game", out_dir, _setup_capture, "capture_kick", 0, 0.8)
	AppState.match_config = MatchConfig.create(ClassicMode.ID, 4)
	_capture_style = CaptureAnimator.Style.HAMMER
	await _shot("game", out_dir, _setup_capture, "capture_hammer", 0, 1.08)
	AppState.match_config = MatchConfig.create(ClassicMode.ID, 4)
	_capture_style = CaptureAnimator.Style.SWORD
	await _shot("game", out_dir, _setup_capture, "capture_knockout", 0, 1.15)
	for funny in [[CaptureAnimator.Style.SNEEZE, "capture_sneeze", 1.2], [CaptureAnimator.Style.CANNON, "capture_cannon", 2.3], [CaptureAnimator.Style.TICKLE, "capture_tickle", 1.0], [CaptureAnimator.Style.ANVIL, "capture_anvil", 1.4], [CaptureAnimator.Style.ARMOR, "capture_armor", 1.35], [CaptureAnimator.Style.SKY_HERO, "capture_sky_hero", 1.2]]:
		AppState.match_config = MatchConfig.create(ClassicMode.ID, 4)
		_capture_style = funny[0]
		await _shot("game", out_dir, _setup_capture, funny[1], 0, funny[2])
	AppState.match_config = MatchConfig.create(SnakesLaddersMode.ID, 2)
	AppState.match_config.board_id = "classic"
	await _shot("snl_game", out_dir, _setup_snake_bite, "snake_mouth_open", 0, 0.45)
	await _shot("snl_game", out_dir, _setup_snake_bite, "snake_bulge", 0, 1.25)
	AppState.match_config = MatchConfig.create(ClassicMode.ID, 2)
	AppState.last_ranking = [2, 0] as Array[int]
	AppState.last_match_pending = true
	await _shot("result", out_dir, func() -> void: pass)
	# Online picker and sign-in popup, without connecting to the live server.
	OnlineService.set("_server_url", "")
	await _shot("online", out_dir, _setup_online_picker, "online_picker")
	await _shot("online", out_dir, _setup_online_search, "online_search")
	await _shot("online", out_dir, func() -> void: _current.call("show_login"), "online_sign_in")
	await _shot("leaderboard", out_dir, _setup_leaderboard)
	await _shot("leaderboard", out_dir, _setup_league, "league")
	await _shot("home", out_dir, func() -> void: _current.add_child(LeagueView.result_popup({"tier": 0, "new_tier": 1, "place": 2, "players": 14, "coins": 150})), "league_result")
	await _shot("tournaments", out_dir, _setup_cups, "cups_player")
	await _shot("tournaments", out_dir, _setup_cup_messages, "cups_messages")
	await _shot("admin", out_dir, _setup_admin, "cups_admin")
	get_tree().quit()


func _shot(screen_id: String, out_dir: String, setup: Callable, file_name: String = "", frames: int = 70, seconds: float = 0.0) -> void:
	var packed: PackedScene = load(SceneRouterScript.SCREENS[screen_id])
	var screen := packed.instantiate()
	get_tree().root.add_child(screen)
	await get_tree().process_frame
	_current = screen
	setup.call()
	if seconds > 0.0:
		var until := Time.get_ticks_msec() + int(seconds * 1000.0)
		while Time.get_ticks_msec() < until:
			await get_tree().process_frame
	else:
		for i in frames:
			await get_tree().process_frame
	var image := get_viewport().get_texture().get_image()
	var path := out_dir.path_join(OS.get_environment("SCREENSHOT_PREFIX") + (file_name if not file_name.is_empty() else screen_id) + ".png")
	image.save_png(path)
	print("saved ", path)
	screen.queue_free()
	await get_tree().process_frame


var _current: Node
var _capture_style: int = 0


## The picker as a connected player sees it, with example counts in place of the server's.
func _setup_online_picker() -> void:
	OnlineService.mode_counts = {"classic": 128, "team_up": 36}
	_current.call("_on_presence", 164, [])
	(_current.get("_status") as Label).text = ""


func _setup_online_search() -> void:
	_setup_online_picker()
	_current.call("_show_room", {"code": "77BFC75B", "status": "LOBBY", "quick": true, "player_count": 4, "bot_fill_ms_left": 15000,
		"players": [{"player_id": OnlineService.player_id, "display_name": "You", "seat": 0}, {"player_id": "p2", "display_name": "Nadia", "seat": 1}, null, null]})


## Pawns spread around the board, two sharing a square, one in a home column.
func _setup_midgame() -> void:
	var m: LocalMatch = _current.get("local_match")
	m.state.set_pawn_progress(0, 0, 4)
	m.state.set_pawn_progress(0, 1, 30)
	m.state.set_pawn_progress(1, 0, 10)
	m.state.set_pawn_progress(1, 1, 10)
	m.state.set_pawn_progress(2, 0, 53)
	m.state.set_pawn_progress(3, 0, 0)
	m.state.set_pawn_progress(3, 1, 22)
	var board: BoardView = _current.get("board")
	board.sync(m.state)


## Snakes & Ladders pawns spread over the board, two sharing a square.
func _setup_snl() -> void:
	var m: SnlMatch = _current.get("snl_match")
	m.state.set_position(0, 23)
	m.state.set_position(1, 23)
	m.state.set_position(2, 58)
	var board: SnlBoardView = _current.get("board")
	board.sync(m.state)
	board.queue_redraw()
	_current.call("_refresh_ui")


## Starts a capture so the picture shows the attack in progress.
func _setup_capture() -> void:
	var board: BoardView = _current.get("board")
	var m: LocalMatch = _current.get("local_match")
	m.state.set_pawn_progress(0, 0, 14)
	m.state.set_pawn_progress(1, 0, 1)
	board.sync(m.state)
	CaptureAnimator.play(board, board.pawn_node(0, 0), board.pawn_node(1, 0), _capture_style, board.cell_size(), board.base_position(1, 0))


## Red stands on the head of the snake 54 -> 31 and gets eaten.
func _setup_snake_bite() -> void:
	var m: SnlMatch = _current.get("snl_match")
	var board: SnlBoardView = _current.get("board")
	m.state.set_position(0, 54)
	m.state.set_position(2, 12)
	board.sync(m.state)
	board.animate_slide(0, 54, 31)


## Two pawns that can move: shows the glowing choice.
func _setup_choice() -> void:
	var m: LocalMatch = _current.get("local_match")
	m.state.set_pawn_progress(0, 0, 5)
	m.state.set_pawn_progress(0, 1, 20)
	m.dice.queue_rolls([3] as Array[int])
	_current.call("_on_dice_pressed")


## The weekly league with a full example group.
func _setup_league() -> void:
	var names := ["Rakib", "Nadia", "Guest 0427", "Arif", "Tanvir", "Mim", "Sabbir", "Lina", "Omar", "Priya", "Hasan", "Zara"]
	var entries: Array = []
	for i in names.size():
		entries.append({"place": i + 1, "display_name": names[i], "points": 940 - i * 80, "me": i == 2})
	_current.call("_on_message", {"type": "LEAGUE", "signed_in": true, "tier": 1, "ends_in_s": 200000, "up": 5, "down": 3, "down_from": 10, "min_points": 100, "entries": entries,
		"leagues": [{"prizes": [300, 150, 75]}, {"prizes": [600, 300, 150]}, {"prizes": [1000, 500, 250]}, {"prizes": [2000, 1000, 500]}]})
	(_current.get("_status") as Label).text = ""


## The leaderboard as a signed-in player sees it, with example players in place of the server's.
func _setup_leaderboard() -> void:
	OnlineService.account = {"account_id": "you", "display_name": "Guest 0427", "stats": {}}
	var names := ["Rakib", "Nadia", "Arif", "Guest 0427", "Tanvir", "Mim", "Sabbir", "Lina"]
	var entries: Array = []
	for i in names.size():
		var wins := 24 - i * 3
		entries.append({"rank": i + 1, "player_id": "you" if names[i] == "Guest 0427" else "p%d" % i, "display_name": names[i],
			"coins_won": 2640 - i * 310, "wins": wins, "games_played": wins + 6 + i, "tournament_wins": 2 if i == 0 else 0})
	_current.call("select_scope", "all")
	_current.call("_on_message", {"type": "LEADERBOARD", "scope": "all", "entries": entries, "me": entries[3], "total": 57})
	OnlineService.account = {}
	(_current.get("_status") as Label).text = ""


static func _iso_in(seconds: int) -> String:
	return Time.get_datetime_string_from_unix_time(int(Time.get_unix_time_from_system()) + seconds) + "Z"


## Cups as a signed-in player sees them: your open match, a live match and the cup list.
func _setup_cups() -> void:
	_current.call("_on_message", {"type": "TOURNAMENT_LIST", "is_admin": false,
		"live": [{"room_id": "r1", "tournament_name": "Friday Night Cup", "round": 0, "rounds": 2, "players": ["Nadia", "Arif"], "viewers": 12}],
		"tournaments": [
			{"tournament_id": "t1", "name": "Friday Night Cup", "status": "IN_PROGRESS", "capacity": 4, "entrant_count": 4, "registered": true, "needs_approval": true, "request_status": "approved", "prize_coins": {"champion": 500, "runner_up": 200, "semi_finalist": 50}, "unread_messages": 1},
			{"tournament_id": "t2", "name": "Sunday Grand Cup", "status": "REGISTRATION", "capacity": 8, "entrant_count": 5, "registered": false, "needs_approval": true, "request_status": "pending", "first_round_at": _iso_in(26 * 3600), "prize_coins": {"champion": 1000, "runner_up": 400, "semi_finalist": 100}},
			{"tournament_id": "t3", "name": "Weekend Cup", "status": "REGISTRATION", "capacity": 16, "entrant_count": 9, "registered": false, "needs_approval": true, "request_status": null, "first_round_at": _iso_in(50 * 3600), "prize_coins": {"champion": 2000, "runner_up": 800, "semi_finalist": 200}},
		]})
	_current.call("_on_message", {"type": "TOURNAMENT_UPDATE", "tournament": {"tournament_id": "t1", "name": "Friday Night Cup", "status": "IN_PROGRESS",
		"prize_coins": {"champion": 500, "runner_up": 200, "semi_finalist": 50},
		"rounds": [[{"status": "CHECKIN", "ready_count": 1, "players": [{"display_name": "Guest 0427"}, {"display_name": "Tanvir"}]}, {"status": "PLAYING", "room_id": "r1", "viewers": 12, "players": [{"display_name": "Nadia"}, {"display_name": "Arif"}]}], [{"status": "WAITING", "players": [null, null]}]],
		"my_match": {"round": 0, "status": "CHECKIN", "opponent_name": "Tanvir", "checkin_deadline": _iso_in(272), "ready": false, "opponent_ready": true}, "points": []}})
	_current.call("_on_message", {"type": "TOURNAMENT_POINTS", "entries": [
		{"rank": 1, "player_id": "p1", "display_name": "Rakib", "points": 260, "cups": 2},
		{"rank": 2, "player_id": "p2", "display_name": "Nadia", "points": 150, "cups": 1},
		{"rank": 3, "player_id": "p3", "display_name": "Arif", "points": 90, "cups": 0}]})
	(_current.get("_status") as Label).text = ""


func _setup_cup_messages() -> void:
	_setup_cups()
	var panel: CupMessages = _current.get("messages")
	panel.open("t1", "Messages with the admin • Friday Night Cup")
	panel.call("_show", [
		{"from": "player", "display_name": "Guest 0427", "text": "Hi! Can I join the Friday cup?"},
		{"from": "admin", "display_name": "Admin", "text": "Yes, you're in. Your semi-final is at 9 PM."},
		{"from": "player", "display_name": "Guest 0427", "text": "Great, I'll be there."}])


## The Admin screen with join requests waiting.
func _setup_admin() -> void:
	(_current.find_child("HealthPanel", true, false) as HealthPanel).show_report({
		"build": "4f1c2ab", "connected_players": 38, "active_matches": 11, "own_matches": 2, "alerts": [{"id": "daily_limit", "text": "At least 72% of Cloudflare's free saves for today is used. At 100% the online game stops until 00:00 UTC.", "now": true}],
		"hours": [{"peak_players": 46, "counts": {"started": 212, "finished": 198, "abandoned": 31, "searches": 170, "wait_s": 1530, "dropped": 24, "back": 19, "errors": 1}}],
		"week": {"rolls": {"rolls": 48210, "p95_ms": 300}, "own_rolls": {"rolls": 2104, "p95_ms": 200}, "regions": {"AS": {"rolls": 45100, "p95_ms": 300}, "EU": {"rolls": 3110, "p95_ms": 150}}},
		"builds": [{"build": "4f1c2ab", "counts": {"finished": 198, "dropped": 24, "errors": 1}, "rolls": {"rolls": 21000, "p95_ms": 300}}, {"build": "65a63dd", "counts": {"finished": 340, "dropped": 51, "errors": 0}, "rolls": {"rolls": 27210, "p95_ms": 400}}],
		"today": {"requests": 21000, "rows": 72400, "gb_s": 7100, "limits": {"requests": 100000, "rows": 100000, "gb_s": 13000}}})
	_current.call("_on_message", {"type": "ADMIN_TOURNAMENTS", "tournaments": [
		{"tournament_id": "t2", "name": "Sunday Grand Cup", "status": "REGISTRATION", "capacity": 8, "entrant_count": 5, "starts_at": _iso_in(25 * 3600), "unread_messages": 1,
			"requests": [{"account_id": "a6", "display_name": "Mim", "wins": 18, "games_played": 40, "cups": 1, "unread": 1}, {"account_id": "a7", "display_name": "Sabbir", "wins": 4, "games_played": 11, "cups": 0, "unread": 0}],
			"entrants": [{"player_id": "a1", "display_name": "Rakib", "unread": 0}, {"player_id": "a2", "display_name": "Nadia", "unread": 0}]}]})
	(_current.get("_status") as Label).text = ""
