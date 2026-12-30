extends Node
## Friends' invites on the phone while the game is closed (autoload "InviteAlerts").
##
## Only in the Android app, through the RsLudoPush plugin (in addons/rsludo_ads);
## elsewhere everything here does nothing. Off until the player says yes. While on and
## signed in, the server knows this phone's Firebase token and a friend can invite it;
## tapping the notification opens rsludo://join/<code>, which InviteLinks picks up.

## They were turned on or off.
signal changed

const PLUGIN_NAME := "RsLudoPush"
const STATE_PATH := "user://invite_alerts.cfg"

var enabled := false
## The question on the Friends screen was answered (or put off); it is asked only once.
var asked := false
var _token := ""
var _plugin: Object = null
var _path := STATE_PATH


func _ready() -> void:
	_load()
	OnlineService.message_received.connect(_on_message)
	if Engine.has_singleton(PLUGIN_NAME):
		use_plugin(Engine.get_singleton(PLUGIN_NAME))


## The Android side (a stand-in in tests).
func use_plugin(plugin: Object) -> void:
	_plugin = plugin
	if _plugin == null:
		return
	_plugin.connect("permission_answered", _on_permission_answered)
	_plugin.connect("token_ready", _on_token_ready)
	refresh()


func available() -> bool:
	return _plugin != null and bool(_plugin.call("available"))


## On, and Android lets them through.
func active() -> bool:
	return enabled and available() and bool(_plugin.call("allowed"))


## Is it time to offer them? Once, to someone who has friends.
func should_offer() -> bool:
	return available() and not enabled and not asked and OnlineService.is_signed_in() \
		and not (OnlineService.friends.get("friends", []) as Array).is_empty()


func turn_on() -> void:
	asked = true
	_save()
	if available():
		_plugin.call("askPermission")


func turn_off() -> void:
	asked = true
	enabled = false
	_save()
	if _plugin != null:
		if not _token.is_empty() and OnlineService.is_connected_to_server():
			OnlineService.send_request({"type": "PUSH_OFF", "token": _token})
		# So that it also ends when the server cannot be told now.
		_plugin.call("deleteToken")
	_token = ""
	changed.emit()


func not_now() -> void:
	asked = true
	_save()
	changed.emit()


## Gives the phone the words in the player's language, and the server the phone's token.
func refresh() -> void:
	if not active():
		return
	_plugin.call("setTexts", Language.say("%s invited you"), Language.say("Tap to play Ludo together."), Language.say("Tap to team up in RS Ludo."))
	if _token.is_empty():
		_plugin.call("requestToken")
	else:
		_tell_server()


func _tell_server() -> void:
	if active() and not _token.is_empty() and OnlineService.is_signed_in() and OnlineService.is_connected_to_server():
		OnlineService.send_request({"type": "PUSH_ON", "token": _token})


func _on_message(message: Dictionary) -> void:
	if str(message.get("type", "")) in ["WELCOME", "AUTH_OK"]:
		refresh()


# Android answers on its own thread.
func _on_permission_answered(allowed: bool) -> void:
	_set_allowed.call_deferred(allowed)


func _on_token_ready(token: String) -> void:
	_set_token.call_deferred(token)


func _set_allowed(allowed: bool) -> void:
	enabled = allowed
	_save()
	refresh()
	changed.emit()


func _set_token(token: String) -> void:
	if not enabled:
		return
	_token = token
	_tell_server()


func _load() -> void:
	var file := ConfigFile.new()
	if file.load(_path) == OK:
		enabled = bool(file.get_value("invites", "enabled", false))
		asked = bool(file.get_value("invites", "asked", false))


func _save() -> void:
	var file := ConfigFile.new()
	file.set_value("invites", "enabled", enabled)
	file.set_value("invites", "asked", asked)
	file.save(_path)
