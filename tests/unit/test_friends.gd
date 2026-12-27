extends "res://tests/test_case.gd"
## Friends list, player sheet, invites, muting and the admin's reports.

const SceneRouterScript := preload("res://scripts/autoload/scene_router.gd")
const FriendsScreen := preload("res://scripts/ui/screens/friends_screen.gd")

var _nav: bool


func _open_screen(id: String) -> Node:
	_nav = SceneRouter.navigation_enabled
	SceneRouter.navigation_enabled = false
	var screen: Node = load(SceneRouterScript.SCREENS[id]).instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	return screen


func _close_screen(screen: Node) -> void:
	SceneRouter.navigation_enabled = _nav
	screen.queue_free()
	OnlineService.friends = {}
	OnlineService.account = {}
	OnlineService.pending_invite = {}
	AppState.pending_online_action = {}
	await tree.process_frame


func _button(root: Node, text: String) -> Button:
	for b in root.find_children("*", "Button", true, false):
		if (b as Button).text == text and not b.is_queued_for_deletion():
			return b
	return null


func _list() -> Dictionary:
	return {"type": "FRIENDS", "signed_in": true,
		"friends": [
			{"account_id": "a3", "display_name": "Zed", "status": "offline", "player_id": null, "wins": 1},
			{"account_id": "a2", "display_name": "Bob", "status": "playing", "player_id": "p2", "wins": 4},
			{"account_id": "a1", "display_name": "Mim", "status": "online", "player_id": "p1", "wins": 9}],
		"requests": [{"account_id": "a4", "display_name": "Cat"}],
		"recent": [{"account_id": "a5", "display_name": "Dan"}],
		"blocked": [{"account_id": "a6", "display_name": "Rude", "player_id": "p6"}]}


func test_friends_who_can_play_now_come_first() -> void:
	var names := FriendsScreen.sorted_friends(_list().friends).map(func(f: Dictionary) -> String: return f.display_name)
	assert_eq(names, ["Mim", "Bob", "Zed"], "online, busy, offline")


func test_lists_know_a_player_by_either_id() -> void:
	OnlineService.call("_handle", _list())
	assert_true(OnlineService.is_friend({"player_id": "p1"}), "by player id")
	assert_true(OnlineService.is_friend({"account_id": "a3"}), "by account id")
	assert_false(OnlineService.is_friend({"player_id": "p6"}), "someone else")
	assert_true(OnlineService.is_blocked({"player_id": "p6"}), "blocked")
	assert_false(OnlineService.is_blocked({"player_id": null, "account_id": null}), "no ids match nobody")
	assert_eq(OnlineService.friend_requests_waiting(), 1)
	assert_eq(OnlineService.call("_about", "BLOCK_PLAYER", {"player_id": null, "account_id": "a1"}), {"type": "BLOCK_PLAYER", "account_id": "a1"})
	OnlineService.call("_set_account", {"account_id": "other", "display_name": "Other"})
	assert_true(OnlineService.friends.is_empty(), "another account does not see them")
	OnlineService.call("_set_account", null)


func test_friends_screen_needs_an_account_but_guests_can_unblock() -> void:
	OnlineService.account = {}
	OnlineService.friends = {"blocked": [{"player_id": "p6", "display_name": "Rude"}]}
	var screen := await _open_screen("friends")
	assert_true(_button(screen, "SIGN IN") != null, "guests are asked to sign in")
	assert_true(_button(screen, "UNBLOCK") != null, "and still see who they blocked")
	await _close_screen(screen)


func test_player_sheet_offers_what_fits() -> void:
	OnlineService.account = {"account_id": "me", "display_name": "Me"}
	OnlineService.friends = _list()
	var host := Control.new()
	tree.root.add_child(host)
	var muted: Array = []
	var stranger := PlayerSheet.open(host, {"player_id": "p9", "display_name": "New", "signed_in": true}, func(v: bool) -> void: muted.append(v))
	assert_true(_button(stranger, "ADD FRIEND") != null, "someone with an account can be added")
	_button(stranger, "MUTE IN THIS MATCH").pressed.emit()
	assert_eq(muted, [true], "mute is one tap")
	var guest := PlayerSheet.open(host, {"player_id": "p8", "display_name": "Guest", "signed_in": false})
	assert_true(_button(guest, "ADD FRIEND") == null, "guests can't be friends")
	assert_true(_button(guest, "MUTE IN THIS MATCH") == null, "nothing to mute outside a match")
	assert_true(_button(guest, "BLOCK") != null and _button(guest, "REPORT") != null, "but can be blocked and reported")
	_button(guest, "BLOCK").pressed.emit()
	assert_true(_button(guest, "TAP AGAIN TO BLOCK") != null, "blocking asks once more")
	assert_true(PopupCard.close_top(), "back closes the sheet")
	var friend := PlayerSheet.open(host, {"player_id": "p1", "display_name": "Mim"})
	assert_true(_button(friend, "REMOVE FRIEND") != null and _button(friend, "ADD FRIEND") == null, "a friend can be removed")
	friend.close()
	var blocked := PlayerSheet.open(host, {"player_id": "p6", "display_name": "Rude"})
	assert_true(_button(blocked, "UNBLOCK") != null and _button(blocked, "BLOCK") == null, "a blocked player can be unblocked")
	_button(blocked, "REPORT").pressed.emit()
	for reason in PlayerSheet.REASONS:
		assert_true(_button(blocked, reason.title) != null, "reason: %s" % reason.title)
	_button(blocked, "Cheating").pressed.emit()
	assert_true(_button(blocked, "SEND REPORT") != null, "then a note and send")
	blocked.close()
	assert_false(PopupCard.close_top(), "nothing left open")
	host.queue_free()
	OnlineService.friends = {}
	OnlineService.account = {}
	await tree.process_frame


## The app's reasons and the server's must match, or reports are refused.
func test_report_reasons_match_the_server() -> void:
	var source := FileAccess.get_file_as_string("res://server/src/friends.js")
	assert_false(source.is_empty(), "the server file is there")
	var line := source.substr(source.find("const REASONS"), 200).get_slice(";", 0)
	for reason in PlayerSheet.REASONS:
		assert_true(line.contains('"%s"' % reason.id), "the server knows %s" % reason.id)
	for answer in ReportsPanel.ANSWERS:
		assert_true(source.contains("%s: {" % answer[1]), "the server knows %s" % answer[1])


func test_invites_open_anywhere_but_not_over_a_match() -> void:
	OnlineService.friends = {}
	var screen := await _open_screen("friends")
	OnlineService.call("_handle", {"type": "INVITE", "from_player_id": "p1", "from_name": "Mim", "room_code": "ABCD1234", "player_count": 2})
	var popup := screen.get_node_or_null("InvitePopup")
	assert_true(popup != null, "the invite pops up")
	_button(popup, "JOIN").pressed.emit()
	assert_eq(AppState.pending_online_action, {"kind": "join", "code": "ABCD1234"}, "JOIN enters the room from the Online screen")
	assert_eq(SceneRouter.last_requested, "online")
	await _close_screen(screen)
	AppState.match_config = MatchConfig.create(ClassicMode.ID, 2)
	var game := await _open_screen("game")
	OnlineService.call("_handle", {"type": "INVITE", "from_player_id": "p1", "from_name": "Mim", "room_code": "ABCD1234", "player_count": 2})
	assert_true(game.get_node_or_null("InvitePopup") == null, "no popup over a match")
	assert_false(OnlineService.pending_invite.is_empty(), "it waits on the Online screen")
	await _close_screen(game)


func test_admin_sees_reports_and_can_end_a_mute() -> void:
	var panel := ReportsPanel.new()
	tree.root.add_child(panel)
	panel.show_reports([
		{"report_id": "r1", "status": "OPEN", "reason": "chat", "note": "keeps insulting", "target_name": "Rude", "reporter_name": "Ann", "times_reported": 2, "messages": [{"text": "awful"}], "muted_until": null},
		{"report_id": "r2", "status": "CLOSED", "outcome": "mute_7", "reason": "voice", "note": "", "target_name": "Loud", "reporter_name": "Bob", "times_reported": 1, "messages": [], "muted_until": "2027-01-08T00:00:00Z"}], 1)
	await tree.process_frame
	for answer in ReportsPanel.ANSWERS:
		assert_true(_button(panel, answer[0]) != null, answer[0])
	assert_true(_button(panel, "END MUTE NOW") != null, "a running mute can be ended")
	var text := " ".join(panel.find_children("*", "Label", true, false).map(func(l: Node) -> String: return (l as Label).text))
	for part in ["awful", "keeps insulting", "reported by Ann", "2 reports", "Muted for 7 days"]:
		assert_true(text.contains(part), part)
	panel.queue_free()
	await tree.process_frame


## Long notes wrap over several lines; they must still rest near the bottom of the screen.
func test_long_notes_stay_on_the_screen() -> void:
	var screen := await _open_screen("friends")
	for text in ["Short.", "Thanks. Your report about somebody with a long name was sent to the admin. ".repeat(3)]:
		screen.show_toast(text)
		await tree.create_timer(0.7).timeout
		var note := (screen.get("_toast") as Control).get_global_rect()
		var view := (screen as Control).get_global_rect()
		assert_true(note.position.y > view.size.y * 0.5 and note.end.y <= view.end.y, "the note is at %s on a screen of %s" % [note, view.size])
	await _close_screen(screen)
