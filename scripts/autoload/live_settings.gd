extends Node
## Live settings: what the admin changes on the server for every player, without an app
## update (server/src/live_settings.js). They come with the online connection, or are
## read once from the server's address when the app opens. The last ones are kept on the
## device; without any, the game uses its built-in values. Everything from the server is
## checked again here, so a wrong value can never break the game.

signal changed

const PATH := "user://live_settings.json"
const PLAY_URL := "https://play.google.com/store/apps/details?id=com.rssmart.rsludo"
const BUILD_SETTING := "rsludo/play/build"
const DAY_S := 86400
## Read again at most this often when the app comes back to the front.
const REFRESH_MS := 30 * 60 * 1000
const FACTOR_MAX := 3

## The checked settings: message, extra_coins, events, daily, mission_factor, off, newest_build,
## match_rooms (only for the admin to see: the server decides where a match is played).
var settings: Dictionary = {}
## The update reminder is shown once per launch.
var update_prompt_shown := false
var _path := PATH
var _request: HTTPRequest
var _last_read_ms := -REFRESH_MS


func _ready() -> void:
	if FileAccess.file_exists(_path):
		apply(JSON.parse_string(FileAccess.get_file_as_string(_path)), false)
	else:
		apply({}, false)
	OnlineService.message_received.connect(_on_message)
	refresh.call_deferred()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_RESUMED and is_node_ready():
		refresh()


func _on_message(message: Dictionary) -> void:
	match str(message.get("type", "")):
		"WELCOME":
			if message.has("live_settings"):
				_last_read_ms = Time.get_ticks_msec()
				apply(message.live_settings)
		"LIVE_SETTINGS":
			apply(message.get("settings"))


## Reads the settings from the server's address, for players who are not connected.
func refresh() -> void:
	var url := settings_url(OnlineService.server_url())
	if url.is_empty() or not is_inside_tree() or Time.get_ticks_msec() - _last_read_ms < REFRESH_MS:
		return
	_last_read_ms = Time.get_ticks_msec()
	if _request == null:
		_request = HTTPRequest.new()
		_request.timeout = 15.0
		_request.request_completed.connect(func(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
			if result == HTTPRequest.RESULT_SUCCESS and code == 200:
				apply(JSON.parse_string(body.get_string_from_utf8())))
		add_child(_request)
	_request.request(url)


## "wss://host/" -> "https://host/settings"; "" when there is no server address.
static func settings_url(server: String) -> String:
	if server.begins_with("wss://"):
		return "https://" + server.trim_prefix("wss://").get_slice("/", 0) + "/settings"
	if server.begins_with("ws://"):
		return "http://" + server.trim_prefix("ws://").get_slice("/", 0) + "/settings"
	return ""


## Takes new settings (anything but a dictionary is ignored). save: from the server, keep them.
func apply(value: Variant, save: bool = true) -> void:
	if not value is Dictionary:
		return
	var now := int(Time.get_unix_time_from_system())
	# End times move to this device's clock, so they are right even when it is not.
	settings = clean(value, now - int(value.get("now", now)) if save else 0)
	Rewards.live_events = settings.events
	Rewards.daily_table = settings.daily if not settings.daily.is_empty() else Rewards.DAILY_COINS
	Missions.factor = settings.mission_factor
	if save:
		var file := FileAccess.open(_path, FileAccess.WRITE)
		if file != null:
			file.store_string(JSON.stringify(settings))
	changed.emit()


## Only known settings with sensible values; the rest falls back to the app's own.
static func clean(raw: Dictionary, clock_shift: int = 0) -> Dictionary:
	var out := {"message": {}, "extra_coins": {}, "events": {}, "daily": [], "mission_factor": 1, "off": [], "newest_build": 0, "match_rooms": 0}
	var message := _dict(raw.get("message"))
	if not _text(message.get("title"), 32).is_empty():
		out.message = {"title": _text(message.title, 32), "text": _text(message.get("text"), 140), "until": _whole(message.get("until")) + clock_shift}
	var extra := _dict(raw.get("extra_coins"))
	if _whole(extra.get("factor")) > 1:
		out.extra_coins = {"factor": mini(_whole(extra.factor), FACTOR_MAX), "until": _whole(extra.get("until")) + clock_shift}
	var events := _dict(raw.get("events"))
	for week in events:
		var event := _dict(events[week])
		var stat := str(event.get("stat", ""))
		var target := _whole(event.get("target"))
		if str(week).is_valid_int() and Rewards.EVENT_GOALS.has(stat) and target >= 1 and not _text(event.get("title"), 32).is_empty():
			out.events[int(str(week))] = {
				"id": "live_%s_%s" % [week, stat], "title": _text(event.title, 32), "text": Rewards.goal_text(stat, target),
				"stat": stat, "target": target, "coins": clampi(_whole(event.get("coins")), 0, 5000),
			}
	if raw.get("daily") is Array and (raw.daily as Array).size() == 7:
		for amount in raw.daily:
			out.daily.append(clampi(_whole(amount), 1, 2000))
	out.mission_factor = clampi(_whole(raw.get("mission_factor", 1)), 1, FACTOR_MAX)
	if raw.get("off") is Array:
		for feature in raw.off:
			out.off.append(str(feature))
	out.newest_build = maxi(0, _whole(raw.get("newest_build")))
	out.match_rooms = clampi(_whole(raw.get("match_rooms")), 0, 100)
	return out


static func _dict(value: Variant) -> Dictionary:
	return value if value is Dictionary else {}


static func _whole(value: Variant) -> int:
	return int(value) if value is int or value is float else 0


static func _text(value: Variant, limit: int) -> String:
	return (value as String).strip_edges().left(limit) if value is String else ""


func _running(key: String) -> Dictionary:
	var entry := _dict(settings.get(key))
	return entry if int(entry.get("until", 0)) > Time.get_unix_time_from_system() else {}


## The admin's message on Home: {title, text, until}, or {} when there is none.
func message() -> Dictionary:
	return _running("message")


## Match coins are multiplied by this (1 most of the time).
func coin_factor() -> int:
	return int(_running("extra_coins").get("factor", 1))


func is_off(feature: String) -> bool:
	return feature in settings.get("off", [])


## Slides for Home's banner: the admin's message and running extra coins.
func slides() -> Array:
	var out: Array = []
	var note := message()
	if not note.is_empty():
		out.append({"title": note.title, "text": note.text, "icon": GameIcon.Kind.GIFT, "tint": Color("b0459f"), "action": SceneRouter.goto.bind("events")})
	var factor := coin_factor()
	if factor > 1:
		out.append({"title": "DOUBLE COINS" if factor == 2 else "TRIPLE COINS", "text": "Every match pays %d times the coins. %s left." % [factor, time_left(int(settings.extra_coins.until))], "icon": GameIcon.Kind.STAR, "tint": Color("b3761b"), "action": SceneRouter.goto.bind("play")})
	return out


static func time_left(until: int) -> String:
	var hours := ceili((until - Time.get_unix_time_from_system()) / 3600.0)
	if hours <= 1:
		return "1 hour"
	if hours <= 48:
		return "%d hours" % hours
	return "%d days" % ceili(hours / 24.0)


# --- Newer version on Google Play -------------------------------------------

## This app's build on Google Play (0: another kind of build, such as the web or test app).
func play_build() -> int:
	return int(ProjectSettings.get_setting(BUILD_SETTING, 0))


func should_offer_update() -> bool:
	return not update_prompt_shown and play_build() > 0 and int(settings.get("newest_build", 0)) > play_build()


## The reminder to update from Google Play. The game can always be played without it.
func update_popup() -> PopupCard:
	update_prompt_shown = true
	var popup := PopupCard.new()
	popup.name = "PlayUpdate"
	popup.box.add_child(UIKit.title("New version ready!", 30, Palette.GOLD_TOP, HORIZONTAL_ALIGNMENT_CENTER))
	popup.box.add_child(UIKit.label("Update RS Ludo on Google Play for the newest features and fixes. Your coins and progress stay.", 18, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER, true))
	popup.add_button("UPDATE", UIKit.ButtonKind.PRIMARY, func() -> void:
		OS.shell_open(PLAY_URL)
		popup.close()).name = "Update"
	popup.add_button("LATER", UIKit.ButtonKind.GHOST, popup.close).name = "Later"
	return popup
