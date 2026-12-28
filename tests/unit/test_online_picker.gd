extends "res://tests/test_case.gd"
## The online screen: tiles that find a match in one tap, the search view, rooms and the sign-in popup.

const SceneRouterScript := preload("res://scripts/autoload/scene_router.gd")
const OnlineScreenScript := preload("res://scripts/ui/screens/online_screen.gd")


func _open() -> Node:
	var scene: PackedScene = load(SceneRouterScript.SCREENS["online"])
	var screen := scene.instantiate()
	tree.root.add_child(screen)
	return screen


func _close(screen: Node) -> void:
	screen.queue_free()
	await tree.process_frame
	OnlineService.picked_game = "classic"
	OnlineService.mode_counts = {}
	OnlineService.online_players = []


func test_each_tile_finds_its_match() -> void:
	assert_eq(OnlineScreenScript.next_action("2", "classic"), {"kind": "quick", "count": 2, "team": false})
	assert_eq(OnlineScreenScript.next_action("4", "quick"), {"kind": "quick", "count": 4, "team": false, "quick_game": true})
	assert_eq(OnlineScreenScript.next_action("team_up", "quick"), {"kind": "quick", "count": 4, "team": true}, "Team Up is always Classic with 4")
	assert_eq(OnlineScreenScript.next_action("6", "kill", 100), {"kind": "quick", "count": 6, "team": false, "kill_game": true, "entry": 100})
	assert_eq(OnlineScreenScript.next_action("friends", "classic"), {"kind": "party"})


func test_player_counts_come_from_the_server() -> void:
	assert_eq(OnlineScreenScript.players_count_text({}, "classic"), "", "nothing until the server sends counts")
	assert_eq(OnlineScreenScript.players_count_text({"classic": 0}, "classic"), "", "an empty game is not advertised")
	assert_eq(OnlineScreenScript.players_count_text({"classic": 1280}, "classic"), "1,280 playing now")
	assert_eq(OnlineScreenScript.group_digits(1234567), "1,234,567")
	assert_eq(OnlineScreenScript.group_digits(999), "999")


func test_presence_keeps_the_mode_counts() -> void:
	OnlineService.call("_handle", {"type": "PRESENCE", "online_count": 3, "players": [], "modes": {"classic": 2, "team_up": 1}})
	assert_eq(OnlineService.mode_counts, {"classic": 2, "team_up": 1})
	OnlineService.call("_handle", {"type": "PRESENCE", "online_count": 3, "players": []})
	assert_eq(OnlineService.mode_counts, {}, "an older server sends none")


func test_picking_a_game_names_it_on_the_tiles() -> void:
	var screen := _open()
	await tree.process_frame
	var tiles: Dictionary = screen.get("_player_tiles")
	assert_eq(tiles.keys(), ["2", "4", "3", "5", "6", "team_up", "friends"])
	(screen.get("_game_buttons")["quick"] as Button).pressed.emit()
	assert_eq(OnlineService.picked_game, "quick")
	assert_eq((tiles["2"].find_child("Subtitle", true, false) as Label).text, "Quick")
	assert_eq((tiles["team_up"].find_child("Subtitle", true, false) as Label).text, "2 vs 2")
	await _close(screen)


func _room(players: Array, extra: Dictionary = {}) -> Dictionary:
	var room := {"room_id": "r1", "code": "77BFC75B", "status": "LOBBY", "host_id": "me", "player_count": 2, "quick": false, "players": players}
	room.merge(extra, true)
	return room


func _seat(id: String, seat: int, ready: bool = true) -> Dictionary:
	return {"player_id": id, "display_name": id.capitalize(), "seat": seat, "ready": ready, "connected": true}


func _shown(screen: Node, text: String) -> bool:
	return screen.find_children("*", "Button", true, false).any(func(b: Node) -> bool: return (b as Button).text == text and (b as Button).is_visible_in_tree())


func test_searching_shows_only_the_search() -> void:
	var old_id := OnlineService.player_id
	OnlineService.player_id = "me"
	var screen := _open()
	await tree.process_frame
	screen.call("hide_login")
	screen.call("_on_message", {"type": "MATCHMAKING_STATUS", "status": "SEARCHING", "room": _room([_seat("me", 0), null], {"quick": true, "bot_fill_ms_left": 18000})})
	assert_true((screen.get("_search_card") as Control).visible)
	assert_true(_shown(screen, "CANCEL"))
	for text in ["START MATCH", "I'M READY", "SHARE INVITE", "COPY", "LEAVE ROOM", "JOIN", "CREATE ROOM"]:
		assert_false(_shown(screen, text), "%s has no place in a search" % text)
	assert_eq((screen.get("_search_seats") as Node).get_child_count(), 2, "one picture per seat")
	screen.call("_on_message", {"type": "LEFT_ROOM"})
	assert_true((screen.get("_picker") as Control).visible, "cancelling brings the tiles back")
	assert_eq((screen.get("_status") as Label).text, "Search cancelled.")
	OnlineService.player_id = old_id
	await _close(screen)


func test_search_countdown() -> void:
	assert_eq(OnlineScreenScript.search_note(20000, 6100), "Starting with bots in 14 s if nobody joins")
	assert_eq(OnlineScreenScript.search_note(20000, 20500), "Starting...")
	assert_eq(OnlineScreenScript.search_note(-1, 5000), "The match starts when everyone is here.", "a server without bots")


func test_a_room_offers_only_what_you_can_do_now() -> void:
	var old_id := OnlineService.player_id
	OnlineService.player_id = "me"
	var screen := _open()
	await tree.process_frame
	screen.call("hide_login")
	screen.call("_show_room", _room([_seat("me", 0), null]))
	assert_true(_shown(screen, "SHARE INVITE") and not _shown(screen, "START MATCH"), "alone: share")
	screen.call("_show_room", _room([_seat("me", 0), _seat("ana", 2, false)]))
	assert_false(_shown(screen, "SHARE INVITE"), "full: nothing to share")
	assert_true((screen.get("_start_button") as Button).disabled, "Ana is not ready yet")
	screen.call("_show_room", _room([_seat("me", 0), _seat("ana", 2)]))
	assert_false((screen.get("_start_button") as Button).disabled, "everyone is ready")
	screen.call("_show_room", _room([_seat("me", 0, false), _seat("ana", 2)], {"host_id": "ana"}))
	assert_true(_shown(screen, "I'M READY") and not _shown(screen, "START MATCH"), "a guest of the room says they are ready")
	OnlineService.player_id = old_id
	await _close(screen)


func test_game_buttons_show_live_counts() -> void:
	var screen := _open()
	await tree.process_frame
	var counts: Dictionary = screen.get("_game_counts")
	assert_false((counts["classic"] as Label).visible, "no count line before the server sends counts")
	OnlineService.mode_counts = {"classic": 12, "quick": 5}
	screen.call("_on_presence", 17, [])
	assert_eq((counts["classic"] as Label).text, "12 playing now")
	assert_eq((counts["quick"] as Label).text, "5 playing now")
	assert_false((screen.get("_players_card") as Control).visible, "nobody else online: no empty list")
	await _close(screen)


func test_a_tile_says_when_there_is_no_server() -> void:
	var screen := _open()
	await tree.process_frame
	(screen.get("_player_tiles")["2"] as Button).pressed.emit()
	assert_true((screen.get("_status") as Label).text.contains("Not connected"), (screen.get("_status") as Label).text)
	assert_eq(screen.get("_queued_action"), {})
	await _close(screen)


func test_sign_in_popup_offers_google_email_and_guest() -> void:
	var old_guest := OnlineService.guest_chosen
	OnlineService.guest_chosen = false
	var screen := _open()
	await tree.process_frame
	assert_false(screen.call("is_login_visible"), "no popup without a server to sign in to")
	screen.call("show_login")
	assert_true(screen.call("is_login_visible"))
	var texts: Array[String] = []
	for button in (screen.get("_login_layer") as Node).find_children("*", "Button", true, false):
		texts.append((button as Button).text)
	assert_true(texts.any(func(t: String) -> bool: return t.begins_with("CONTINUE WITH GOOGLE")), str(texts))
	assert_true(texts.has("SIGN IN WITH EMAIL"), str(texts))
	assert_true(texts.any(func(t: String) -> bool: return t.begins_with("PLAY AS GUEST")), str(texts))
	assert_false(texts.any(func(t: String) -> bool: return t.contains("FACEBOOK")), "no Facebook unless the server offers it")
	var guest: Button = (screen.get("_login_layer") as Node).find_child("GuestButton", true, false)
	guest.pressed.emit()
	assert_false(screen.call("is_login_visible"), "guest play closes the popup")
	assert_true(OnlineService.guest_chosen, "and is remembered for this launch")
	screen.call("show_login")
	OnlineService.account = {"account_id": "a1", "display_name": "Rakib", "stats": {}}
	OnlineService.account_changed.emit(OnlineService.account)
	assert_false(screen.call("is_login_visible"), "signing in closes the popup")
	OnlineService.account = {}
	OnlineService.account_changed.emit(OnlineService.account)
	OnlineService.guest_chosen = old_guest
	await _close(screen)

