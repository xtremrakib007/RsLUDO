extends Node
## Notices when the game was opened from an invite link (web page with ?join=, or the
## Android app started or brought back by rsludo://join/<code>) and keeps the room code
## until the Online screen joins it.

## A new invite link arrived while the game was already running.
signal code_received(code: String)

## Room code from an invite link that has not been joined yet.
var pending_code := ""
## Tests turn this off so the runner's own launch link is never read.
var read_launch_links := true
## The last link read, so the same Android intent is not used twice.
var _last_link := ""


func _ready() -> void:
	check_launch_link()


func _notification(what: int) -> void:
	# Android hands the app a new intent when a link opens it while it is running.
	if what == NOTIFICATION_APPLICATION_RESUMED or what == NOTIFICATION_APPLICATION_FOCUS_IN:
		if check_launch_link():
			code_received.emit(pending_code)
			_open_online_screen()


## Reads the link the game was opened with. True when it brought a new room code.
func check_launch_link() -> bool:
	if not read_launch_links:
		return false
	return receive_link(InviteLink.launch_link())


## Takes an invite link (or bare code). True when it brought a new room code.
func receive_link(link: String) -> bool:
	if link.is_empty() or link == _last_link:
		return false
	_last_link = link
	var code := InviteLink.code_from_link(link)
	if code.is_empty():
		return false
	pending_code = code
	InviteLink.forget_web_link()
	return true


## The room code to join, which is then forgotten.
func take_pending() -> String:
	var code := pending_code
	pending_code = ""
	return code


## Brings up the Online screen for a link that arrived mid-session, unless a match
## or the opening logo is showing (the splash goes there by itself).
func _open_online_screen() -> void:
	if OnlineService.active_match:
		return
	var scene := get_tree().current_scene
	if scene == null:
		return
	var path := scene.scene_file_path
	if path.ends_with("online.tscn") or path.ends_with("splash.tscn") or path.ends_with("game.tscn") or path.ends_with("snl_game.tscn") or path.ends_with("snl_online_game.tscn"):
		return
	if not AppState.has_profile():
		AppState.create_guest_profile()
	SceneRouter.goto("online")
