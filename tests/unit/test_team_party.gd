extends "res://tests/test_case.gd"
## Team Up with a friend online: the partner joins with a team code, then the pair
## searches together and plays 2 vs 2 against random players.

const SceneRouterScript := preload("res://scripts/autoload/scene_router.gd")
const OnlineScreenScript := preload("res://scripts/ui/screens/online_screen.gd")


func _player(id: String, seat: int, party: bool = true, connected: bool = true) -> Dictionary:
	return {"player_id": id, "display_name": id.capitalize(), "seat": seat, "ready": true, "connected": connected, "party": party}


func _party_room(players: Array, quick: bool = false) -> Dictionary:
	return {"room_id": "r1", "code": "AB12CD34", "status": "LOBBY", "player_count": 4, "host_id": "me", "team": true, "quick": quick, "party_lobby": not quick, "players": players}


func test_party_state_follows_the_room() -> void:
	var waiting := _party_room([_player("me", 0), null, null, null])
	assert_eq(OnlineScreenScript.party_state(waiting, "me"), "waiting")
	var ready := _party_room([_player("me", 0), null, _player("ana", 2), null])
	assert_eq(OnlineScreenScript.party_state(ready, "me"), "ready")
	var away := _party_room([_player("me", 0), null, _player("ana", 2, true, false), null])
	assert_eq(OnlineScreenScript.party_state(away, "me"), "waiting", "can't search while the partner is offline")
	var searching := _party_room([_player("me", 0), _player("x", 1, false), _player("ana", 2), null], true)
	assert_eq(OnlineScreenScript.party_state(searching, "me"), "searching")
	assert_eq(OnlineScreenScript.party_state(searching, "x"), "", "a random player is not in the party")
	var friends_room := {"status": "LOBBY", "team": true, "quick": false, "players": [_player("me", 0, false), null, null, null]}
	assert_eq(OnlineScreenScript.party_state(friends_room, "me"), "", "a normal friends' room is not a party")
	var playing := searching.duplicate()
	playing.status = "PLAYING"
	assert_eq(OnlineScreenScript.party_state(playing, "me"), "")


func test_partner_is_the_party_player_on_your_team() -> void:
	# Two pairs matched together: each partner is on their own side.
	var room := _party_room([_player("me", 0), _player("cat", 1), _player("ana", 2), _player("dov", 3)], true)
	assert_eq(str(OnlineScreenScript.partner_of(room, "me").get("player_id", "")), "ana")
	assert_eq(str(OnlineScreenScript.partner_of(room, "cat").get("player_id", "")), "dov")
	assert_eq(OnlineScreenScript.team_colours(0), "Red and Yellow")
	assert_eq(OnlineScreenScript.team_colours(3), "Green and Blue")


func test_party_text_gives_the_code_then_the_partner() -> void:
	var waiting := _party_room([_player("me", 0), null, null, null])
	assert_true(OnlineScreenScript.party_text(waiting, "me").contains("invite"), "says how to bring a friend in")
	var ready := _party_room([_player("me", 0), null, _player("ana", 2), null])
	var text := OnlineScreenScript.party_text(ready, "me")
	assert_true(text.contains("Ana is your partner"), text)
	assert_true(text.contains("Red and Yellow"), text)
	var searching := _party_room([_player("me", 0), _player("x", 1, false), _player("ana", 2), null], true)
	assert_true(OnlineScreenScript.party_text(searching, "me").contains("3 of 4"), "search progress")
	assert_eq(OnlineScreenScript.party_text({"status": "LOBBY", "players": []}, "me"), "")


func test_online_screen_party_buttons() -> void:
	var old_id: String = OnlineService.player_id
	OnlineService.player_id = "me"
	var scene: PackedScene = load(SceneRouterScript.SCREENS["online"])
	var screen := scene.instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	screen.call("hide_login")
	var start: Button = screen.get("_start_button")
	var ready_button: Button = screen.get("_ready_button")
	var copy: Button = screen.get("_copy_code_button")
	var leave: Button = screen.get("_leave_button")
	screen.call("_on_message", {"type": "ROOM_CREATED", "room": _party_room([_player("me", 0), null, null, null])})
	assert_true((screen.get("_room_card") as Control).visible)
	assert_false((screen.get("_picker") as Control).visible, "the room card takes the picker's place")
	assert_false(start.visible, "waits for the partner")
	assert_false(copy.disabled, "the team code can be copied")
	assert_eq((screen.get("_code_label") as Label).text, "AB12CD34")
	assert_false(ready_button.visible)
	assert_eq(leave.text, "LEAVE TEAM")
	screen.call("_on_message", {"type": "ROOM_SNAPSHOT", "room": _party_room([_player("me", 0), null, _player("ana", 2), null])})
	assert_true(start.visible and not start.disabled, "both here: find opponents")
	assert_eq(start.text, "FIND OPPONENTS")
	assert_eq(screen.get("_party"), "ready")
	screen.call("_on_message", {"type": "MATCHMAKING_STATUS", "status": "SEARCHING", "room": _party_room([_player("me", 0), null, _player("ana", 2), null], true)})
	assert_true((screen.get("_search_card") as Control).visible, "searching has its own view")
	assert_true((screen.get("_search_title") as Label).text.contains("You and Ana"))
	screen.call("_on_message", {"type": "PARTY_UPDATE", "reason": "PARTNER_LEFT", "room": _party_room([_player("me", 0), null, null, null])})
	assert_eq(screen.get("_party"), "waiting")
	assert_true((screen.get("_status") as Label).text.contains("partner left"))
	screen.call("_on_message", {"type": "LEFT_ROOM"})
	assert_eq(screen.get("_party"), "")
	assert_true((screen.get("_picker") as Control).visible, "the picker comes back after leaving")
	# A normal friends' room still has the usual buttons.
	screen.call("_on_message", {"type": "ROOM_SNAPSHOT", "room": {"code": "ABCD1234", "status": "LOBBY", "host_id": "me", "player_count": 2, "players": [_player("me", 0, false), null]}})
	assert_false(ready_button.visible, "you are ready already")
	assert_false(start.visible, "nobody to start with yet")
	assert_eq(leave.text, "LEAVE ROOM")
	screen.queue_free()
	await tree.process_frame
	OnlineService.player_id = old_id
	OnlineService.picked_game = "classic"


func test_party_invite_says_team_up_partner() -> void:
	var old_invite: Dictionary = OnlineService.pending_invite
	OnlineService.pending_invite = {"type": "INVITE", "from_name": "Ana", "room_code": "AB12CD34", "player_count": 4, "party": true}
	var scene: PackedScene = load(SceneRouterScript.SCREENS["online"])
	var screen := scene.instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	assert_true((screen.get("_invite_label") as Label).text.contains("Team Up partner"))
	screen.queue_free()
	await tree.process_frame
	OnlineService.pending_invite = old_invite


func test_how_to_play_explains_team_up_with_a_friend() -> void:
	var scene: PackedScene = load(SceneRouterScript.SCREENS["rules"])
	var screen := scene.instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	var found := false
	for label in screen.find_children("*", "Label", true, false):
		if (label as Label).text.contains("TEAM UP with a friend"):
			found = true
	assert_true(found, "How to Play tells you how to team up with a friend online")
	screen.queue_free()
	await tree.process_frame
