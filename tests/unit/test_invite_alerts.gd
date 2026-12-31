extends "res://tests/test_case.gd"
## Friends' invites on the phone while the game is closed (scripts/net/invite_alerts.gd).

const AlertsScript := preload("res://scripts/net/invite_alerts.gd")
const SceneRouterScript := preload("res://scripts/autoload/scene_router.gd")
const PATH := "user://invite_alerts_test.cfg"


## Stands in for the RsLudoPush Android plugin.
class FakePlugin:
	extends Object
	signal permission_answered(allowed: bool)
	signal token_ready(token: String)
	var has_firebase := true
	var is_allowed := false
	var texts: Array = []
	var deleted := 0

	func available() -> bool:
		return has_firebase

	func allowed() -> bool:
		return is_allowed

	func askPermission() -> void:
		permission_answered.emit(is_allowed)

	func requestToken() -> void:
		token_ready.emit("phone-token")

	func deleteToken() -> void:
		deleted += 1

	func setTexts(title: String, text: String, party: String) -> void:
		texts = [title, text, party]


func _node(plugin: Object) -> Node:
	var node: Node = AlertsScript.new()
	node.set("_path", PATH)
	node.use_plugin(plugin)
	return node


func _friends(on_phone: bool) -> Dictionary:
	return {"friends": [{"account_id": "a3", "display_name": "Zed", "status": "offline", "player_id": null, "wins": 1, "on_phone": on_phone}]}


func _forget() -> void:
	OnlineService.account = {}
	OnlineService.friends = {}
	OnlineService.room_snapshot = {}
	OnlineService.pending_invite = {}
	OnlineService.set("_invite_when_ready", {})
	if FileAccess.file_exists(PATH):
		DirAccess.remove_absolute(PATH)


func test_on_until_the_player_turns_them_off() -> void:
	_forget()
	OnlineService.account = {"account_id": "me", "display_name": "Me"}
	var plugin := FakePlugin.new()
	var node := _node(plugin)
	assert_true(node.enabled, "on from the start")
	assert_false(node.active(), "but Android has not allowed it yet")
	assert_eq(node.get("_token"), "", "so nothing leaves the phone")
	plugin.is_allowed = true
	node.call("_on_notifications_answered")
	await tree.process_frame
	assert_true(node.active(), "Android's answer to the reminders counts here too")
	assert_eq(node.get("_token"), "phone-token", "the phone's token is known")
	assert_eq(plugin.texts[0], "%s invited you")
	node.turn_off()
	assert_eq([node.active(), node.get("_token"), plugin.deleted], [false, "", 1], "off again")
	var again := _node(plugin)
	again.call("_load")
	again.refresh()
	await tree.process_frame
	assert_eq([again.active(), again.get("_token")], [false, ""], "off stays off after a restart")
	again.turn_on()
	await tree.process_frame
	await tree.process_frame
	assert_eq([again.active(), again.get("_token")], [true, "phone-token"], "until the player turns them on")
	again.free()
	node.free()
	plugin.free()
	_forget()


func test_nothing_in_builds_without_firebase() -> void:
	var node := _node(null)
	assert_false(node.available(), "no Android app")
	node.turn_on()
	node.turn_off()
	node.refresh()
	node.free()
	var plugin := FakePlugin.new()
	plugin.has_firebase = false
	plugin.is_allowed = true
	node = _node(plugin)
	node.enabled = true
	node.refresh()
	assert_false(node.active(), "an app without Firebase details")
	assert_true(plugin.texts.is_empty(), "stays quiet")
	node.free()
	plugin.free()
	_forget()


func test_the_words_keep_the_place_for_the_name_in_bangla() -> void:
	var before := Language.current
	Language.use("bn")
	var title := Language.say("%s invited you")
	assert_true("%s" in title and not "invited" in title, "got: " + title)
	assert_false("invite" in Language.say("Your invite is on Rafi's phone."), "the note afterwards")
	Language.use(before)


func test_an_offline_friend_with_the_phone_app_can_be_invited() -> void:
	_forget()
	OnlineService.account = {"account_id": "me", "display_name": "Me"}
	var nav := SceneRouter.navigation_enabled
	SceneRouter.navigation_enabled = false
	for on_phone: bool in [false, true]:
		OnlineService.friends = _friends(on_phone)
		var screen: Node = load(SceneRouterScript.SCREENS["friends"]).instantiate()
		tree.root.add_child(screen)
		await tree.process_frame
		# The list shows only while connected; the row itself is what matters here.
		screen.call("_friend_row", OnlineService.friends.friends[0])
		var invites := screen.find_children("*", "Button", true, false).filter(func(b: Button) -> bool: return b.text == "INVITE")
		assert_eq(invites.size(), 1 if on_phone else 0, "INVITE for a phone that takes invites: %s" % on_phone)
		screen.queue_free()
		await tree.process_frame
	SceneRouter.navigation_enabled = nav
	assert_true(OnlineService.invite_friend(OnlineService.friends.friends[0]), "makes a room first")
	assert_eq(OnlineService.call("_about", "INVITE_PLAYER", OnlineService.get("_invite_when_ready")), {"type": "INVITE_PLAYER", "account_id": "a3"}, "then invites by account")
	_forget()


func test_an_invite_you_already_took_goes_away() -> void:
	_forget()
	var invite := {"type": "INVITE", "from_player_id": "p1", "from_name": "Ann", "room_code": "AB12CD34", "player_count": 2}
	OnlineService.call("_handle", invite)
	assert_false(OnlineService.pending_invite.is_empty(), "waiting for an answer")
	OnlineService.call("_handle", {"type": "ROOM_SNAPSHOT", "room": {"code": "AB12CD34", "status": "LOBBY"}})
	assert_true(OnlineService.pending_invite.is_empty(), "joined through the notification")
	OnlineService.call("_handle", invite)
	assert_true(OnlineService.pending_invite.is_empty(), "and not asked again in the room")
	OnlineService.call("_set_in_room", false)
	_forget()
