extends Node
## Reminders the phone shows when the app is closed: the daily bonus is ready, or the
## streak is about to end (autoload "Reminders").
##
## Only in the Android app, through the RsLudoReminders plugin (in addons/rsludo_ads);
## elsewhere everything here does nothing. The phone shows them itself: no server knows
## about them. They are on from the start, as soon as Android lets them through: newer
## phones ask the player once (ask_first). One switch in Settings turns them off. At most one a day, in the early evening, and only for the first week.

## They were turned on or off.
signal changed

const PLUGIN_NAME := "RsLudoReminders"
const STATE_PATH := "user://reminders.cfg"
## Time of day they are shown, on the phone's clock.
const HOUR := 18
const DAY_S := 86400
## Not sooner than this after leaving the app.
const SOONEST_S := 2 * 3600

## What the player wants. active() also needs Android to let them through.
var enabled := true
## Android's own question was shown; the game asks for it by itself only once.
var asked := false
var _plugin: Object = null
var _path := STATE_PATH


func _ready() -> void:
	_load()
	if Engine.has_singleton(PLUGIN_NAME):
		use_plugin(Engine.get_singleton(PLUGIN_NAME))


## The Android side (a stand-in in tests).
func use_plugin(plugin: Object) -> void:
	_plugin = plugin
	if _plugin != null and _plugin.has_signal("permission_answered"):
		_plugin.connect("permission_answered", _on_permission_answered)
	refresh()


func _notification(what: int) -> void:
	# Going to the background, or coming back: the plan follows what was claimed.
	if what == NOTIFICATION_APPLICATION_PAUSED or what == NOTIFICATION_APPLICATION_RESUMED:
		refresh()


func available() -> bool:
	return _plugin != null


## On, and Android lets them through.
func active() -> bool:
	return available() and enabled and bool(_plugin.call("allowed"))


## The first time on Home: on newer phones Android asks whether RS Ludo may show
## notifications. The answer counts for friends' invites too.
func ask_first() -> void:
	if available() and enabled and not asked:
		turn_on()


func turn_on() -> void:
	asked = true
	enabled = true
	_save()
	if available():
		_plugin.call("askPermission")


func turn_off() -> void:
	asked = true
	enabled = false
	_save()
	refresh()
	changed.emit()


func _on_permission_answered(allowed: bool) -> void:
	# Android answers on its own thread.
	_set_allowed.call_deferred(allowed)


func _set_allowed(_allowed: bool) -> void:
	# After a no, they start by themselves if the player allows them in the phone's settings.
	refresh()
	changed.emit()


## Plans the coming reminders anew.
func refresh() -> void:
	if not available():
		return
	_plugin.call("cancelAll")
	if not active():
		return
	var bias := int(Time.get_time_zone_from_system().get("bias", 0))
	var second := posmod(int(Time.get_unix_time_from_system()) + bias * 60, DAY_S)
	for item in plan(second, not AppState.can_claim_daily(), AppState.daily_last_day, AppState.daily_streak, Rewards.today()):
		_plugin.call("schedule", item.id, item.seconds, Language.say(item.title), Language.say(item.text))


## What to show and when, as [{id, seconds from now, title, text}]:
## the next bonus while the streak still runs, then after 3 and 7 days away.
static func plan(second_of_day: int, claimed_today: bool, last_day: int, streak: int, today: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var this_evening := HOUR * 3600 - second_of_day
	var first := 1 if claimed_today or this_evening < SOONEST_S else 0
	for days in [first, 3, 7]:
		var next := Rewards.next_streak(last_day, streak, today + days)
		var coins := Rewards.daily_coins(next)
		var title := "Your daily bonus is ready"
		var text := "%d free coins are waiting for you in RS Ludo." % coins
		if next > 2:
			title = "Keep your %d-day streak" % (next - 1)
			text = "Claim %d coins today, or your streak starts again." % coins
		elif days == 7:
			title = "Time for a game of Ludo?"
			text = "New missions and %d free coins are waiting." % coins
		out.append({"id": days + 1, "seconds": this_evening + days * DAY_S, "title": title, "text": text})
	return out


func _load() -> void:
	var file := ConfigFile.new()
	if file.load(_path) == OK:
		enabled = bool(file.get_value("reminders", "enabled", true))
		asked = bool(file.get_value("reminders", "asked", false))


func _save() -> void:
	var file := ConfigFile.new()
	file.set_value("reminders", "enabled", enabled)
	file.set_value("reminders", "asked", asked)
	file.save(_path)
