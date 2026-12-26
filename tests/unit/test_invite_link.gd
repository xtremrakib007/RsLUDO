extends "res://tests/test_case.gd"
## Invite links: a link that opens a friend's room or Team Up party, the SHARE INVITE
## button, and joining when the game is opened from a link.

const SceneRouterScript := preload("res://scripts/autoload/scene_router.gd")
const OnlineScreenScript := preload("res://scripts/ui/screens/online_screen.gd")


func _player(id: String, seat: int, party: bool = false) -> Dictionary:
	return {"player_id": id, "display_name": id.capitalize(), "seat": seat, "ready": false, "connected": true, "party": party}


func _open() -> Node:
	var scene: PackedScene = load(SceneRouterScript.SCREENS["online"])
	var screen := scene.instantiate()
	tree.root.add_child(screen)
	return screen


func _close(screen: Node) -> void:
	screen.queue_free()
	await tree.process_frame
	InviteLinks.pending_code = ""


func test_codes_are_read_from_links_and_typed_text() -> void:
	assert_eq(InviteLink.code_from_link("https://xtremrakib007.github.io/RsLUDO/?join=AB12CD34"), "AB12CD34")
	assert_eq(InviteLink.code_from_link("https://example.com/game/index.html?web=1&join=ab12cd34#top"), "AB12CD34", "any order, any case")
	assert_eq(InviteLink.code_from_link("rsludo://join/AB12CD34"), "AB12CD34", "the Android app's own link")
	assert_eq(InviteLink.code_from_link("rsludo://join/ab12cd34/"), "AB12CD34")
	assert_eq(InviteLink.code_from_link("  ab12cd34 "), "AB12CD34", "a bare code works too")
	assert_eq(InviteLink.code_from_link("https://xtremrakib007.github.io/RsLUDO/"), "", "the plain game page is no invite")
	assert_eq(InviteLink.code_from_link("https://xtremrakib007.github.io/RsLUDO/?join=AB12"), "", "too short")
	assert_eq(InviteLink.code_from_link("https://x.io/?join=AB12CD3%3C"), "", "only letters and numbers")
	assert_eq(InviteLink.code_from_link("rsludo://other/AB12CD34"), "")
	assert_eq(InviteLink.code_from_link(""), "")


func test_links_point_at_the_web_game() -> void:
	assert_eq(InviteLink.link_for("ab12cd34"), "https://xtremrakib007.github.io/RsLUDO/?join=AB12CD34")
	assert_eq(InviteLink.link_for("AB12CD34", "https://xtremrakib007.github.io/RsLUDO/?join=OLD00000#x"), "https://xtremrakib007.github.io/RsLUDO/?join=AB12CD34", "the page's own query is dropped")
	assert_eq(InviteLink.link_for("AB12CD34", "https://example.com/ludo"), "https://example.com/ludo/?join=AB12CD34")
	assert_eq(InviteLink.link_for("AB12CD34", "https://example.com/ludo/index.html"), "https://example.com/ludo/index.html?join=AB12CD34")
	assert_eq(InviteLink.link_for("nope"), "", "no link without a real code")
	assert_eq(InviteLink.app_link_for("AB12CD34"), "rsludo://join/AB12CD34")
	assert_eq(InviteLink.code_from_link(InviteLink.link_for("AB12CD34")), "AB12CD34", "a link reads back as its code")
	assert_eq(InviteLink.base_url(), "https://xtremrakib007.github.io/RsLUDO/", "off the web, the project setting")


func test_the_invite_message_has_the_link_and_the_code() -> void:
	var link := InviteLink.link_for("AB12CD34")
	var team := InviteLink.message_for("AB12CD34", link, true)
	assert_true(team.contains(link))
	assert_true(team.contains("AB12CD34 under JOIN A FRIEND"))
	assert_true(team.contains("Team Up partner"))
	assert_false(InviteLink.message_for("AB12CD34", link, false).contains("Team Up"))
	assert_eq(InviteLink.whatsapp_url("Hi & join: https://x.io/?join=AB12CD34"), "https://wa.me/?text=Hi%20%26%20join%3A%20https%3A%2F%2Fx.io%2F%3Fjoin%3DAB12CD34")


func test_android_manifest_opens_app_links() -> void:
	var xml := InviteLink.android_intent_filter()
	assert_true(xml.contains("android.intent.action.VIEW"))
	assert_true(xml.contains("android.intent.category.BROWSABLE"))
	assert_true(xml.contains("android:scheme=\"rsludo\" android:host=\"join\""))
	assert_eq(xml.count("<intent-filter>"), 1)
	assert_eq(xml.count("</intent-filter>"), 1)


func test_share_only_while_a_friend_can_join() -> void:
	var party := {"code": "AB12CD34", "status": "LOBBY", "team": true, "party_lobby": true, "host_id": "me", "players": [_player("me", 0, true), null, null, null]}
	assert_true(OnlineScreenScript.can_share_invite(party, "me"), "a party waiting for its partner")
	var full_party := party.duplicate(true)
	full_party.players[2] = _player("ana", 2, true)
	assert_false(OnlineScreenScript.can_share_invite(full_party, "me"), "the partner is already here")
	var friends := {"code": "AB12CD34", "status": "LOBBY", "host_id": "me", "players": [_player("me", 0), null]}
	assert_true(OnlineScreenScript.can_share_invite(friends, "me"), "a friends' room with a free seat")
	var full := friends.duplicate(true)
	full.players[1] = _player("bo", 1)
	assert_false(OnlineScreenScript.can_share_invite(full, "me"))
	var quick := {"code": "AB12CD34", "status": "LOBBY", "quick": true, "players": [_player("me", 0), null]}
	assert_false(OnlineScreenScript.can_share_invite(quick, "me"), "random matches are not shared")
	var playing := friends.duplicate(true)
	playing.status = "PLAYING"
	assert_false(OnlineScreenScript.can_share_invite(playing, "me"))


func test_room_card_offers_share_invite() -> void:
	var screen := _open()
	var old_id := OnlineService.player_id
	OnlineService.player_id = "me"
	screen.call("_show_room", {"room_id": "r1", "code": "AB12CD34", "status": "LOBBY", "player_count": 4, "host_id": "me", "team": true, "quick": false, "party_lobby": true, "players": [_player("me", 0, true), null, null, null]})
	var share: Button = screen.find_child("ShareInviteButton", true, false)
	assert_not_null(share)
	assert_false(share.disabled, "a waiting team can share its link")
	var message := str(screen.call("invite_message"))
	assert_true(message.contains("https://xtremrakib007.github.io/RsLUDO/?join=AB12CD34"))
	assert_true(message.contains("Team Up partner"))
	OnlineService.player_id = old_id
	await _close(screen)


func test_a_link_brings_its_code_once() -> void:
	InviteLinks.pending_code = ""
	assert_true(InviteLinks.receive_link("https://xtremrakib007.github.io/RsLUDO/?join=AB12CD34"))
	assert_eq(InviteLinks.pending_code, "AB12CD34")
	assert_false(InviteLinks.receive_link("https://xtremrakib007.github.io/RsLUDO/?join=AB12CD34"), "the same Android intent is read again on resume")
	assert_false(InviteLinks.receive_link("https://xtremrakib007.github.io/RsLUDO/"), "a link without a code changes nothing")
	assert_eq(InviteLinks.take_pending(), "AB12CD34")
	assert_eq(InviteLinks.pending_code, "")
	assert_true(InviteLinks.receive_link("rsludo://join/EF56AB78"))
	assert_eq(InviteLinks.take_pending(), "EF56AB78")


func test_opening_from_a_link_skips_sign_in_and_fills_the_code() -> void:
	InviteLinks.pending_code = "AB12CD34"
	var screen := _open()
	assert_false(bool(screen.call("is_login_visible")), "a friend's invite goes straight to their room")
	var code_field: LineEdit = screen.get("_code")
	assert_eq(code_field.text, "AB12CD34")
	if not OnlineService.is_connected_to_server():
		assert_eq(InviteLinks.pending_code, "AB12CD34", "kept until the server is connected")
	await _close(screen)
