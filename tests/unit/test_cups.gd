extends "res://tests/test_case.gd"
## Real cups: join requests, READY for your match, live watching, messages with the
## admin and the Admin screen.

const SceneRouterScript := preload("res://scripts/autoload/scene_router.gd")
const TournamentsScreen := preload("res://scripts/ui/screens/tournaments_screen.gd")
const AdminScreen := preload("res://scripts/ui/screens/admin_screen.gd")
const GameScreen := preload("res://scripts/ui/screens/game_screen.gd")
const BaseScreenScript := preload("res://scripts/ui/screens/base_screen.gd")


func _iso_in(seconds: int) -> String:
	return Time.get_datetime_string_from_unix_time(int(Time.get_unix_time_from_system()) + seconds) + "Z"


func test_admin_screen_is_registered() -> void:
	assert_true(SceneRouterScript.SCREENS.has("admin"), "admin route is registered")


func test_cup_texts() -> void:
	assert_eq(TournamentsScreen.prizes_text({"champion": 500, "runner_up": 200, "semi_finalist": 50}), "Prizes in coins: winner 500, runner-up 200, each semi-finalist 50", "prize line")
	assert_eq(TournamentsScreen.prizes_text({"champion": 0, "runner_up": 0, "semi_finalist": 0}), "", "no prizes, no line")
	assert_eq(TournamentsScreen.join_button_text(true, false, false), "ASK TO JOIN", "cups the admin approves")
	assert_eq(TournamentsScreen.join_button_text(false, false, false), "JOIN", "open cups")
	assert_eq(TournamentsScreen.join_button_text(true, false, true), "CANCEL REQUEST", "a waiting request")
	assert_eq(TournamentsScreen.join_button_text(true, true, false), "LEAVE", "already in")
	assert_eq(TournamentsScreen.message_button_text(2), "MESSAGE ADMIN (2 new)", "unread badge")
	assert_eq(TournamentsScreen.countdown_text(299), "4:59 left to tap READY, or you lose by walkover", "countdown")
	assert_eq(TournamentsScreen.countdown_text(0), "Time is up.", "countdown ends")
	assert_eq(TournamentsScreen.match_line({"status": "COMPLETED", "result": "walkover", "winner_name": "Ann", "players": [{"display_name": "Ann"}, {"display_name": "Ben"}]}), "Ann  vs  Ben  →  Ann (walkover)", "walkover line")
	assert_eq(TournamentsScreen.match_line({"status": "COMPLETED", "result": "no_contest", "winner_name": null, "players": [{"display_name": "Ann"}, {"display_name": "Ben"}]}), "Ann  vs  Ben  →  nobody came, both out", "no-show line")
	assert_eq(TournamentsScreen.match_line({"status": "PLAYING", "viewers": 3, "players": [{"display_name": "Ann"}, {"display_name": "Ben"}]}), "Ann  vs  Ben  •  playing now • 3 watching", "live line")


func test_watch_and_notice_texts() -> void:
	assert_eq(GameScreen.watching_text("Ann", "roll"), "Watching live: Ann's turn to roll", "watcher hint")
	assert_eq(GameScreen.viewers_text(0), "", "nobody watching")
	assert_eq(GameScreen.viewers_text(1), "1 person watching", "one viewer")
	assert_eq(GameScreen.viewers_text(4), "4 people watching", "viewers")
	var call := BaseScreenScript.online_notice_text({"type": "TOURNAMENT_CALL", "opponent_name": "Ben", "checkin_ms_left": 300000})
	assert_true(call.contains("Ben") and call.contains("READY") and call.contains("5 min"), "match call note: " + call)
	assert_true(BaseScreenScript.online_notice_text({"type": "TOURNAMENT_REQUEST_ANSWERED", "tournament_name": "Cup", "approved": true}).begins_with("You're in Cup"), "approved note")
	assert_true(BaseScreenScript.online_notice_text({"type": "TOURNAMENT_REQUEST_ANSWERED", "tournament_name": "Cup", "approved": false}).contains("declined"), "declined note")
	assert_eq(BaseScreenScript.online_notice_text({"type": "CUP_PRIZES", "coins": 300}), "Cup prize: +300 coins!", "prize note")
	assert_eq(BaseScreenScript.online_notice_text({"type": "ROOM_SNAPSHOT"}), "", "other messages need no note")
	assert_eq(CupMessages.line_text({"from": "admin", "text": "Hi"}, false), "Admin: Hi", "player sees the admin")
	assert_eq(CupMessages.line_text({"from": "player", "display_name": "Ann", "text": "Hello"}, true), "Ann: Hello", "admin sees the player")
	assert_eq(CupMessages.line_text({"from": "player", "display_name": "Ann", "text": "Hello"}, false), "You: Hello", "own message")


func test_admin_time_helpers() -> void:
	assert_eq(AdminScreen.round_count(4), 2, "4 players: semi-finals and final")
	assert_eq(AdminScreen.round_count(8), 3, "8 players")
	assert_eq(AdminScreen.round_count(16), 4, "16 players")
	var unix := AdminScreen.local_to_unix("2027-01-05 20:30")
	assert_true(unix > 0, "a written time is read")
	assert_eq(AdminScreen.local_text(unix), "2027-01-05 20:30", "local time round trip")
	assert_eq(AdminScreen.local_to_unix("tomorrow"), -1, "not a time")
	assert_eq(AdminScreen.local_to_unix("2027-13-05 20:30"), -1, "no month 13")
	assert_true(AdminScreen.utc_iso(0) == "1970-01-01T00:00:00Z", "UTC time for the server")
	assert_eq(AdminScreen.request_line({"display_name": "Ann", "wins": 12, "games_played": 30, "cups": 1}), "Ann  •  12 wins in 30 games, 1 cup", "request line")


func test_tournaments_screen_shows_live_matches_and_your_open_match() -> void:
	var scene: PackedScene = load(SceneRouterScript.SCREENS["tournaments"])
	var screen := scene.instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	screen.call("_on_message", {"type": "TOURNAMENT_LIST", "is_admin": false, "live": [{"room_id": "r1", "tournament_name": "Friday Cup", "round": 0, "rounds": 2, "players": ["Ann", "Ben"], "viewers": 2}], "tournaments": [
		{"tournament_id": "t1", "name": "Friday Cup", "status": "IN_PROGRESS", "capacity": 4, "entrant_count": 4, "registered": true, "needs_approval": true, "request_status": "approved", "prize_coins": {"champion": 500, "runner_up": 200, "semi_finalist": 0}, "unread_messages": 1},
		{"tournament_id": "t2", "name": "Sunday Cup", "status": "REGISTRATION", "capacity": 8, "entrant_count": 1, "registered": false, "needs_approval": true, "request_status": "pending", "first_round_at": _iso_in(3600)},
	]})
	var live: VBoxContainer = screen.get("_live_box")
	var rows := 0
	for child in live.get_children():
		if not child.is_queued_for_deletion():
			rows += 1
	assert_eq(rows, 1, "one live match is listed")
	var found_watch := false
	for b in live.find_children("*", "Button", true, false):
		if (b as Button).text == "WATCH":
			found_watch = true
	assert_true(found_watch, "the live match has a WATCH button")
	var list: VBoxContainer = screen.get("_list_box")
	var texts: Array[String] = []
	for b in list.find_children("*", "Button", true, false):
		texts.append((b as Button).text)
	assert_true(texts.has("CANCEL REQUEST"), "a waiting request can be taken back: %s" % str(texts))
	assert_true(texts.has("MESSAGE ADMIN (1 new)"), "unread messages show on the cup: %s" % str(texts))
	screen.call("_on_message", {"type": "TOURNAMENT_UPDATE", "tournament": {"tournament_id": "t1", "name": "Friday Cup", "status": "IN_PROGRESS", "rounds": [[{"status": "CHECKIN", "ready_count": 1, "players": [{"display_name": "Me"}, {"display_name": "Ben"}]}, {"status": "PLAYING", "room_id": "r1", "viewers": 2, "players": [{"display_name": "Ann"}, {"display_name": "Cat"}]}], [{"status": "WAITING", "players": [null, null]}]], "my_match": {"round": 0, "status": "CHECKIN", "opponent_name": "Ben", "checkin_deadline": _iso_in(240), "ready": false, "opponent_ready": true}, "points": []}})
	assert_true((screen.get("_my_card") as Control).visible, "your match card shows")
	var ready: Button = screen.get("_ready_button")
	assert_not_null(ready, "READY button while your match is open")
	await tree.process_frame
	var countdown: Label = screen.get("_countdown")
	assert_true(countdown != null and countdown.text.contains("left to tap READY"), "the check-in time counts down")
	var bracket_watch := false
	for b in (screen.get("_detail_box") as Node).find_children("*", "Button", true, false):
		if (b as Button).text == "WATCH":
			bracket_watch = true
	assert_true(bracket_watch, "a match being played can be watched from the bracket")
	screen.queue_free()
	await tree.process_frame


func test_admin_screen_lists_requests_with_approve_decline_and_message() -> void:
	var scene: PackedScene = load(SceneRouterScript.SCREENS["admin"])
	var screen := scene.instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	assert_eq((screen.get("_round_edits") as Array).size(), 3, "8 players by default: three round times")
	screen.call("_set_capacity", 16)
	assert_eq((screen.get("_round_edits") as Array).size(), 4, "16 players: four round times")
	screen.call("_on_message", {"type": "ADMIN_TOURNAMENTS", "tournaments": [{"tournament_id": "t1", "name": "Friday Cup", "status": "REGISTRATION", "capacity": 8, "entrant_count": 1, "starts_at": _iso_in(3600), "unread_messages": 1,
		"requests": [{"account_id": "a2", "display_name": "Ben", "wins": 3, "games_played": 9, "cups": 0, "unread": 1}],
		"entrants": [{"player_id": "a1", "display_name": "Ann", "unread": 0}]}]})
	var texts: Array[String] = []
	for b in (screen.get("_list_box") as Node).find_children("*", "Button", true, false):
		texts.append((b as Button).text)
	for want in ["APPROVE", "DECLINE", "MESSAGE (1)", "MESSAGE", "START NOW", "CANCEL CUP"]:
		assert_true(texts.has(want), "%s button on the admin screen: %s" % [want, str(texts)])
	screen.queue_free()
	await tree.process_frame


func test_watched_messages_never_touch_your_own_room() -> void:
	var saved_room := OnlineService.room_snapshot
	var saved_watch := OnlineService.watching
	OnlineService.watching = false
	OnlineService.room_snapshot = {"room_id": "mine", "status": "LOBBY"}
	OnlineService._handle({"type": "MATCH_EVENT", "spectator": true, "room": {"room_id": "other", "status": "PLAYING"}})
	assert_eq(str(OnlineService.room_snapshot.get("room_id", "")), "mine", "a watcher message is ignored when not watching")
	OnlineService.room_snapshot = saved_room
	OnlineService.watching = saved_watch


func test_watching_shows_the_board_without_dice_chat_or_seat() -> void:
	AppState.match_config = MatchConfig.create(ClassicMode.ID, 2)
	var seats: Array = MatchConfig.seats_for_count(2)
	var progress := {}
	for seat in seats:
		progress[str(seat)] = [-1, -1, -1, -1]
	OnlineService.active_match = true
	OnlineService.watching = true
	OnlineService.local_seat = -1
	OnlineService.room_snapshot = {
		"status": "PLAYING", "player_count": 2, "turn_ms_left": 10000, "turn_timeout_ms": 10000, "viewers": 3, "tournament_name": "Friday Cup",
		"players": [{"seat": int(seats[0]), "player_id": "a", "display_name": "Ann", "connected": true}, {"seat": int(seats[1]), "player_id": "b", "display_name": "Ben", "connected": true}],
		"state": {"seats": seats, "progress": progress, "turn_index": 0, "phase": 0, "last_roll": 0, "consecutive_sixes": 0, "finish_order": [], "forfeited": [], "sequence": 0},
	}
	var screen: Node = load(SceneRouterScript.SCREENS["game"]).instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	await tree.process_frame
	assert_true(screen.get("chat") == null, "watchers get no chat")
	var hint := (screen.get("_hint_label") as Label).text
	assert_true(hint.begins_with("Watching live: ") and hint.ends_with("turn to roll"), "the hint says whose turn it is: " + hint)
	assert_true((screen.get("_timer_label") as Label).text.contains("3 people watching"), "the viewer count shows")
	screen.call("_on_dice_pressed")
	assert_false(bool(screen.get("_busy")), "a watcher's tap on the dice does nothing")
	screen.queue_free()
	await tree.process_frame
	OnlineService.active_match = false
	OnlineService.watching = false
	OnlineService.room_snapshot = {}
	AppState.match_config = MatchConfig.create(ClassicMode.ID, 4)
