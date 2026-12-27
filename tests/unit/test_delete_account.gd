extends "res://tests/test_case.gd"
## Deleting the account from the Online Account screen.

const SceneRouterScript := preload("res://scripts/autoload/scene_router.gd")


func _screen(providers: Dictionary) -> Control:
	OnlineService.account = {"account_id": "a1", "display_name": "Ann", "email": "ann@example.com", "providers": providers}
	var screen: Control = load(SceneRouterScript.SCREENS["account"]).instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	return screen


func _close(screen: Control) -> void:
	OnlineService.account = {}
	OnlineService.social_providers = []
	screen.queue_free()
	await tree.process_frame


func test_a_password_account_confirms_with_its_password() -> void:
	var screen := await _screen({"password": true, "linked": false})
	assert_false(screen.get("_delete_card").visible, "nothing to delete by accident")
	screen.get("_delete_open").pressed.emit()
	assert_true(screen.get("_delete_card").visible, "the button opens the explanation first")
	assert_true(screen.get("_delete_password").visible, "asks for the password")
	assert_eq(screen.get("_delete_confirm").text, "DELETE FOREVER")
	screen.call("_show_delete", false)
	assert_false(screen.get("_delete_card").visible, "KEEP MY ACCOUNT closes it")
	await _close(screen)


func test_a_google_account_confirms_with_google() -> void:
	OnlineService.social_providers = ["google"]
	var screen := await _screen({"password": true, "linked": true, "social": ["google"]})
	screen.get("_delete_open").pressed.emit()
	assert_false(screen.get("_delete_password").visible, "no password to type")
	assert_true(str(screen.get("_delete_note").text).contains("Google"), "says to sign in with Google")
	assert_eq(screen.get("_delete_confirm").text, "CONTINUE TO DELETE")
	await _close(screen)


func test_the_app_is_a_guest_after_deleting() -> void:
	var screen := await _screen({"password": true, "linked": false})
	var token: String = OnlineService.get("_session_token")
	var shown_name: String = OnlineService.get("_display_name")
	OnlineService.set("_session_token", "secret")
	OnlineService.call("_handle", {"type": "ACCOUNT_DELETED", "player_id": "p1"})
	assert_false(OnlineService.is_signed_in(), "signed out")
	assert_eq(str(OnlineService.get("_session_token")), "", "the old sign-in is forgotten")
	assert_true(str(screen.get("_status").text).contains("was deleted"), "and the player is told")
	OnlineService.set("_session_token", token)
	OnlineService.set("_display_name", shown_name)
	OnlineService.call("_save_profile")
	await _close(screen)
