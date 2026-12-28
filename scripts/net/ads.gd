extends Node
## AdMob ads in the Android app (autoload "Ads").
##
## Two kinds of ad, both optional for the player's game:
## - a rewarded video the player chooses to watch for coins (Rewards > Free
##   coins, and "double your coins" on the result screen);
## - a full-screen ad now and then when leaving the result screen, at the
##   gentle rate in AdRules. Never during a turn, an online match or a cup.
##
## Everything here is a no-op without the RsLudoAds Android plugin
## (addons/rsludo_ads): on the web game, on desktop and in plain test builds.
## The ad IDs come from project settings rsludo/ads/* (Google's test IDs until
## the real ones are built in by tools/set_ad_ids.sh).

## The rewarded video became ready to show, or stopped being ready.
signal rewarded_ready_changed(ready: bool)
## Whether to show the "Ad privacy choices" button changed (after consent).
signal privacy_options_changed(required: bool)

const PLUGIN_NAME := "RsLudoAds"
const STATE_PATH := "user://ads.cfg"
## Google's official sample IDs: they always show labelled test ads.
const TEST_APP_ID := "ca-app-pub-3940256099942544~3347511713"
const TEST_REWARDED_ID := "ca-app-pub-3940256099942544/5224354917"
const TEST_INTERSTITIAL_ID := "ca-app-pub-3940256099942544/1033173712"
## Screens with a match on them: ads are neither loaded nor shown there.
const MATCH_SCENES := ["res://scenes/screens/game.tscn", "res://scenes/screens/snl_game.tscn", "res://scenes/screens/snl_online_game.tscn"]
## Seconds after the app opens before the consent check and SDK start, so
## the splash and home screen draw smoothly first.
const START_DELAY_S := 2.0
## While a match is on screen, loading waits and checks again this often.
const MATCH_RECHECK_S := 20.0

## True once consent allows ads and the SDK has started.
var ready_for_ads: bool = false
## Google's consent service says the player must be able to change their choice.
var privacy_options_required: bool = false

var _plugin: Object = null
var _rewarded_ready := false
var _interstitial_ready := false
var _showing := false
var _reward_done: Callable
var _reward_earned := false
var _after_interstitial: Callable
var _rewarded_failures := 0
var _interstitial_failures := 0
var _opened_s := 0.0
var _last_ad_s := 0.0
var _last_video_s := 0.0
var _matches_since_ad := 0
var _muted_before := false
## Daily limits, kept in user://ads.cfg.
var _free_day := -1
var _free_count := 0
var _double_day := -1
var _double_count := 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_opened_s = _now()
	_load_state()
	if not enabled_in_settings() or not Engine.has_singleton(PLUGIN_NAME):
		return
	use_plugin(Engine.get_singleton(PLUGIN_NAME))
	get_tree().create_timer(START_DELAY_S).timeout.connect(_start)


## True when this build has the ads plugin (the Android app).
func available() -> bool:
	return _plugin != null


static func enabled_in_settings() -> bool:
	return bool(ProjectSettings.get_setting("rsludo/ads/enabled", true))


## Connects to the Android plugin, or to a stand-in in tests.
func use_plugin(plugin: Object) -> void:
	_plugin = plugin
	if plugin == null:
		return
	var handlers := {
		"consent_finished": _on_consent_finished,
		"sdk_ready": _on_sdk_ready,
		"rewarded_loaded": _on_rewarded_loaded,
		"rewarded_failed_to_load": _on_rewarded_failed_to_load,
		"rewarded_earned": _on_rewarded_earned,
		"rewarded_closed": _on_rewarded_closed,
		"rewarded_failed_to_show": _on_rewarded_failed_to_show,
		"interstitial_loaded": _on_interstitial_loaded,
		"interstitial_failed_to_load": _on_interstitial_failed_to_load,
		"interstitial_closed": _on_interstitial_closed,
		"interstitial_failed_to_show": _on_interstitial_failed_to_show,
		"privacy_options_closed": _on_privacy_options_closed,
	}
	for signal_name: String in handlers:
		if plugin.has_signal(signal_name) and not plugin.is_connected(signal_name, handlers[signal_name]):
			# Deferred: the plugin reports from Android's threads.
			plugin.connect(signal_name, handlers[signal_name], CONNECT_DEFERRED)


func _start() -> void:
	if _plugin == null:
		return
	_plugin.call("requestConsent", 0, "")


# --- Rewarded video ---------------------------------------------------------

func rewarded_ready() -> bool:
	return ready_for_ads and _rewarded_ready and not _showing


## Free coins from Rewards: videos left today.
func free_videos_left(day: int = Rewards.today()) -> int:
	return AdRules.left_today(day, _free_day, _free_count, AdRules.FREE_PER_DAY)


## "Double your coins" videos left today.
func double_videos_left(day: int = Rewards.today()) -> int:
	return AdRules.left_today(day, _double_day, _double_count, AdRules.DOUBLE_PER_DAY)


## Shows the video for Rewards > Free coins. done(coins) gets the coins added (0 if
## the video was closed early or could not show).
func watch_for_free_coins(done: Callable) -> void:
	if free_videos_left() <= 0:
		done.call(0)
		return
	_show_rewarded(func(earned: bool) -> void:
		var amount := 0
		if earned:
			_free_count = _count_for_today(_free_day, _free_count) + 1
			_free_day = Rewards.today()
			_save_state()
			amount = AdRules.FREE_COINS
			AppState.add_ad_reward(amount)
		done.call(amount))


## Shows the video that doubles a match's coins. done(coins) as above.
func watch_to_double(match_coins: int, tournament: bool, done: Callable) -> void:
	var amount := AdRules.double_amount(match_coins, tournament)
	if amount <= 0 or double_videos_left() <= 0:
		done.call(0)
		return
	_show_rewarded(func(earned: bool) -> void:
		if earned:
			_double_count = _count_for_today(_double_day, _double_count) + 1
			_double_day = Rewards.today()
			_save_state()
			AppState.add_ad_reward(amount)
		done.call(amount if earned else 0))


func _count_for_today(saved_day: int, count: int) -> int:
	return count if saved_day == Rewards.today() else 0


func _show_rewarded(done: Callable) -> void:
	if not rewarded_ready():
		done.call(false)
		return
	_showing = true
	_reward_done = done
	_reward_earned = false
	_set_rewarded_ready(false)
	_quiet_audio(true)
	_plugin.call("showRewarded")


func _on_rewarded_earned(_type: String, _amount: int) -> void:
	_reward_earned = true


func _on_rewarded_closed() -> void:
	_finish_rewarded()


func _on_rewarded_failed_to_show(_message: String) -> void:
	_reward_earned = false
	_finish_rewarded()


func _finish_rewarded() -> void:
	_showing = false
	_quiet_audio(false)
	_last_video_s = _now()
	var done := _reward_done
	_reward_done = Callable()
	var earned := _reward_earned
	_reward_earned = false
	if done.is_valid():
		done.call(earned)
	_load_rewarded()


func _on_rewarded_loaded() -> void:
	_rewarded_failures = 0
	_set_rewarded_ready(true)


func _on_rewarded_failed_to_load(_code: int, _message: String) -> void:
	_rewarded_failures += 1
	_set_rewarded_ready(false)
	_retry(_load_rewarded, _rewarded_failures)


func _set_rewarded_ready(value: bool) -> void:
	if _rewarded_ready == value:
		return
	_rewarded_ready = value
	rewarded_ready_changed.emit(rewarded_ready())


func _load_rewarded() -> void:
	if _plugin == null or not ready_for_ads or _rewarded_ready:
		return
	if _in_match():
		# Nothing loads during a match, to keep play smooth on small phones.
		_later(_load_rewarded)
		return
	_plugin.call("loadRewarded", unit_id("rewarded"))


# --- Full-screen ad between matches -------------------------------------------

## The result screen calls this once per finished match that may be followed by
## an ad (offline matches and online games outside tournaments).
func count_finished_match() -> void:
	_matches_since_ad += 1


func interstitial_due() -> bool:
	return ready_for_ads and _interstitial_ready and not _showing \
		and AdRules.interstitial_due(_matches_since_ad, _now(), _opened_s, _last_ad_s, _last_video_s)


## Leaving the result screen: shows a full-screen ad first when one is due, then
## calls next. Calls next straight away when no ad is due.
func then_maybe_interstitial(next: Callable) -> void:
	if not interstitial_due():
		next.call()
		return
	_showing = true
	_after_interstitial = next
	_interstitial_ready = false
	_quiet_audio(true)
	_plugin.call("showInterstitial")


func _on_interstitial_closed() -> void:
	_matches_since_ad = 0
	_last_ad_s = _now()
	_finish_interstitial()


func _on_interstitial_failed_to_show(_message: String) -> void:
	_finish_interstitial()


func _finish_interstitial() -> void:
	_showing = false
	_quiet_audio(false)
	var next := _after_interstitial
	_after_interstitial = Callable()
	if next.is_valid():
		next.call()
	_load_interstitial()


func _on_interstitial_loaded() -> void:
	_interstitial_failures = 0
	_interstitial_ready = true


func _on_interstitial_failed_to_load(_code: int, _message: String) -> void:
	_interstitial_failures += 1
	_interstitial_ready = false
	_retry(_load_interstitial, _interstitial_failures)


func _load_interstitial() -> void:
	if _plugin == null or not ready_for_ads or _interstitial_ready:
		return
	if _in_match():
		_later(_load_interstitial)
		return
	_plugin.call("loadInterstitial", unit_id("interstitial"))


# --- Consent and start ------------------------------------------------------

func _on_consent_finished(can_request: bool, privacy_required: bool, _error: String) -> void:
	if privacy_options_required != privacy_required:
		privacy_options_required = privacy_required
		privacy_options_changed.emit(privacy_required)
	if not can_request:
		return
	var rating := str(ProjectSettings.get_setting("rsludo/ads/max_content_rating", "T"))
	var test_devices := str(ProjectSettings.get_setting("rsludo/ads/test_device_ids", ""))
	if _plugin != null:
		_plugin.call("initialize", rating, test_devices)


func _on_sdk_ready() -> void:
	ready_for_ads = true
	_load_rewarded()
	_load_interstitial()


## Opens Google's form to change ad privacy choices (Settings).
func show_privacy_options() -> void:
	if _plugin != null:
		_plugin.call("showPrivacyOptions")


func _on_privacy_options_closed(_error: String) -> void:
	pass


# --- Helpers ----------------------------------------------------------------

## The ad unit for "rewarded" or "interstitial": the built-in one, or Google's test unit.
static func unit_id(kind: String) -> String:
	var fallback := TEST_REWARDED_ID if kind == "rewarded" else TEST_INTERSTITIAL_ID
	var id := str(ProjectSettings.get_setting("rsludo/ads/android_%s_unit" % kind, fallback)).strip_edges()
	return id if AdRules.valid_unit_id(id) else fallback


func _retry(load_again: Callable, failures: int) -> void:
	if not is_inside_tree():
		return
	get_tree().create_timer(AdRules.retry_delay(failures)).timeout.connect(load_again)


## Tries a held-back load again a little later.
func _later(load_again: Callable) -> void:
	if is_inside_tree():
		get_tree().create_timer(MATCH_RECHECK_S).timeout.connect(load_again)


func _in_match() -> bool:
	if not is_inside_tree():
		return false
	var scene := get_tree().current_scene
	return scene != null and scene.scene_file_path in MATCH_SCENES


## Silences the game while an ad plays, and restores it after.
func _quiet_audio(quiet: bool) -> void:
	var bus := AudioServer.get_bus_index("Master")
	if bus < 0:
		return
	if quiet:
		_muted_before = AudioServer.is_bus_mute(bus)
		AudioServer.set_bus_mute(bus, true)
	else:
		AudioServer.set_bus_mute(bus, _muted_before)


func _now() -> float:
	return Time.get_ticks_msec() / 1000.0


func _load_state() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(STATE_PATH) != OK:
		return
	_free_day = int(cfg.get_value("limits", "free_day", -1))
	_free_count = int(cfg.get_value("limits", "free_count", 0))
	_double_day = int(cfg.get_value("limits", "double_day", -1))
	_double_count = int(cfg.get_value("limits", "double_count", 0))


func _save_state() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("limits", "free_day", _free_day)
	cfg.set_value("limits", "free_count", _free_count)
	cfg.set_value("limits", "double_day", _double_day)
	cfg.set_value("limits", "double_count", _double_count)
	if cfg.save(STATE_PATH) != OK:
		push_warning("Could not save ad limits.")


## Tests: forget counters and the plugin.
func reset_for_tests() -> void:
	if _plugin != null:
		for connection in get_incoming_connections():
			var sig: Signal = connection.signal
			if sig.get_object() == _plugin:
				sig.disconnect(connection.callable)
	_plugin = null
	ready_for_ads = false
	privacy_options_required = false
	_rewarded_ready = false
	_interstitial_ready = false
	_showing = false
	_reward_done = Callable()
	_after_interstitial = Callable()
	_rewarded_failures = 0
	_interstitial_failures = 0
	_opened_s = _now() - AdRules.FIRST_AD_AFTER_S - 1.0
	_last_ad_s = 0.0
	_last_video_s = 0.0
	_matches_since_ad = 0
	_free_day = -1
	_free_count = 0
	_double_day = -1
	_double_count = 0
