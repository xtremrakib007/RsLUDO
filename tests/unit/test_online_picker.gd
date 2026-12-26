extends "res://tests/test_case.gd"
## The online picker: sign-in popup, SELECT PLAYERS, SELECT GAME with live counts, NEXT.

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
	OnlineService.picked_players = "4"
	OnlineService.picked_game = "classic"
	OnlineService.mode_counts = {}


func test_games_that_fit_each_players_choice() -> void:
	assert_eq(OnlineScreenScript.games_for_players("2"), ["classic", "quick"])
	assert_eq(OnlineScreenScript.games_for_players("3"), ["classic", "quick"])
	assert_eq(OnlineScreenScript.games_for_players("4"), ["classic", "team_up", "quick"])
	assert_eq(OnlineScreenScript.games_for_players("friends"), ["team_up"], "a friend's team always plays Team Up")
	assert_eq(OnlineScreenScript.game_unavailable_text("2", "team_up"), "Team Up needs 4 players.")
	assert_eq(OnlineScreenScript.game_unavailable_text("friends", "classic"), "With a friend you play Team Up.")
	assert_eq(OnlineScreenScript.game_unavailable_text("4", "team_up"), "")


func test_next_finds_random_players_or_makes_a_team_code() -> void:
	assert_eq(OnlineScreenScript.next_action("2", "classic"), {"kind": "quick", "count": 2, "team": false})
	assert_eq(OnlineScreenScript.next_action("4", "classic"), {"kind": "quick", "count": 4, "team": false})
	assert_eq(OnlineScreenScript.next_action("4", "team_up"), {"kind": "quick", "count": 4, "team": true})
	assert_eq(OnlineScreenScript.next_action("3", "team_up"), {"kind": "quick", "count": 3, "team": false}, "never Team Up with 3")
	assert_eq(OnlineScreenScript.next_action("friends", "team_up"), {"kind": "party"})
	assert_eq(OnlineScreenScript.room_choice("friends", "team_up"), {"count": 4, "team": true})
	assert_eq(OnlineScreenScript.room_choice("3", "classic"), {"count": 3, "team": false})


func test_player_counts_come_from_the_server() -> void:
	assert_eq(OnlineScreenScript.players_count_text({}, "classic"), "", "no line until the server sends counts")
	assert_eq(OnlineScreenScript.players_count_text({"classic": 0}, "classic"), "No one playing yet. Be the first!")
	assert_eq(OnlineScreenScript.players_count_text({"classic": 1280}, "classic"), "Players: 1,280")
	assert_eq(OnlineScreenScript.players_count_text({"team_up": 7}, "team_up"), "Players: 7")
	assert_eq(OnlineScreenScript.group_digits(1234567), "1,234,567")
	assert_eq(OnlineScreenScript.group_digits(999), "999")


func test_presence_keeps_the_mode_counts() -> void:
	OnlineService.call("_handle", {"type": "PRESENCE", "online_count": 3, "players": [], "modes": {"classic": 2, "team_up": 1}})
	assert_eq(OnlineService.mode_counts, {"classic": 2, "team_up": 1})
	OnlineService.call("_handle", {"type": "PRESENCE", "online_count": 3, "players": []})
	assert_eq(OnlineService.mode_counts, {}, "an older server sends none")


func test_picking_players_limits_the_games() -> void:
	var screen := _open()
	await tree.process_frame
	var tiles: Dictionary = screen.get("_player_tiles")
	var games: Dictionary = screen.get("_game_buttons")
	assert_eq(tiles.size(), 4, "2, 3 and 4 players online, and 2 friends 2 online")
	assert_eq(OnlineService.picked_players, "4", "4 players online is picked first")
	assert_true((tiles["4"] as Button).button_pressed)
	(games["team_up"] as Button).pressed.emit()
	assert_eq(OnlineService.picked_game, "team_up")
	(tiles["2"] as Button).pressed.emit()
	assert_eq(OnlineService.picked_game, "classic", "Team Up is not possible with 2 players")
	assert_true((games["team_up"] as Button).disabled)
	assert_false((tiles["4"] as Button).button_pressed, "only one players choice is ticked")
	(tiles["friends"] as Button).pressed.emit()
	assert_eq(OnlineService.picked_game, "team_up")
	assert_true((games["classic"] as Button).disabled)
	assert_false((games["team_up"] as Button).disabled)
	await _close(screen)


func test_game_buttons_show_live_counts() -> void:
	var screen := _open()
	await tree.process_frame
	var counts: Dictionary = screen.get("_game_counts")
	assert_false((counts["classic"] as Label).get_parent().visible, "no count line before the server sends counts")
	OnlineService.mode_counts = {"classic": 12, "team_up": 0}
	screen.call("_on_presence", 12, [])
	assert_eq((counts["classic"] as Label).text, "Players: 12")
	assert_eq((counts["team_up"] as Label).text, "No one playing yet. Be the first!")
	(screen.get("_player_tiles")["3"] as Button).pressed.emit()
	assert_eq((counts["team_up"] as Label).text, "Team Up needs 4 players.", "a game you can't pick says why")
	await _close(screen)


func test_next_needs_a_connection() -> void:
	var screen := _open()
	await tree.process_frame
	(screen.get("_next_button") as Button).pressed.emit()
	assert_true((screen.get("_status") as Label).text.contains("Not connected"), (screen.get("_status") as Label).text)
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

