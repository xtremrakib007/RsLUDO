extends "res://tests/test_case.gd"
## AdMob: ad limits, the rewarded-video and between-match flows (with a stand-in
## for the Android plugin), and that nothing shows without the plugin (web, desktop).

const SceneRouterScript := preload("res://scripts/autoload/scene_router.gd")
const ExportPluginPath := "res://addons/rsludo_ads/ads_export_plugin.gd"


## Stands in for the RsLudoAds Android plugin: same signals, records calls.
class FakePlugin:
	extends Object
	signal consent_finished(can_request: bool, privacy_required: bool, error: String)
	signal sdk_ready
	signal rewarded_loaded
	signal rewarded_failed_to_load(code: int, message: String)
	signal rewarded_earned(type: String, amount: int)
	signal rewarded_closed
	signal rewarded_failed_to_show(message: String)
	signal interstitial_loaded
	signal interstitial_failed_to_load(code: int, message: String)
	signal interstitial_closed
	signal interstitial_failed_to_show(message: String)
	signal privacy_options_closed(error: String)

	var calls: Array[String] = []
	var last_unit := ""

	func requestConsent(_geo: int, _device: String) -> void:
		calls.append("requestConsent")

	func initialize(_rating: String, _devices: String) -> void:
		calls.append("initialize")

	func loadRewarded(unit: String) -> void:
		calls.append("loadRewarded")
		last_unit = unit

	func loadInterstitial(unit: String) -> void:
		calls.append("loadInterstitial")
		last_unit = unit

	func showRewarded() -> void:
		calls.append("showRewarded")

	func showInterstitial() -> void:
		calls.append("showInterstitial")

	func showPrivacyOptions() -> void:
		calls.append("showPrivacyOptions")


var _fake: FakePlugin
var _coins_before := 0


func _setup(start_sdk: bool = true) -> void:
	Ads.reset_for_tests()
	_coins_before = AppState.coins
	_fake = FakePlugin.new()
	Ads.use_plugin(_fake)
	if start_sdk:
		_fake.consent_finished.emit(true, false, "")
		await tree.process_frame
		_fake.sdk_ready.emit()
		await tree.process_frame


func _teardown() -> void:
	Ads.reset_for_tests()
	AppState.coins = _coins_before
	AppState.save_profile()
	if is_instance_valid(_fake):
		_fake.free()


func test_limits_and_amounts() -> void:
	assert_eq(AdRules.left_today(10, 9, 5, 5), 5, "a new day starts the count again")
	assert_eq(AdRules.left_today(10, 10, 2, 5), 3, "videos left today")
	assert_eq(AdRules.left_today(10, 10, 9, 5), 0, "never below zero")
	assert_eq(AdRules.double_amount(50, false), 50, "doubles the match coins")
	assert_eq(AdRules.double_amount(300, false), AdRules.DOUBLE_MAX, "capped")
	assert_eq(AdRules.double_amount(100, true), 0, "never for cup matches")
	assert_eq(AdRules.double_amount(0, false), 0, "nothing to double")
	assert_eq(AdRules.retry_delay(1), 30.0, "first retry")
	assert_eq(AdRules.retry_delay(20), 600.0, "retries back off to 10 minutes")


func test_between_match_ad_is_gentle() -> void:
	var now := 10000.0
	var opened := now - 1000.0
	assert_false(AdRules.interstitial_due(2, now, opened, 0.0, 0.0), "not before the 3rd match")
	assert_true(AdRules.interstitial_due(3, now, opened, 0.0, 0.0), "after 3 matches")
	assert_false(AdRules.interstitial_due(3, now, now - 60.0, 0.0, 0.0), "not right after the app opens")
	assert_false(AdRules.interstitial_due(5, now, opened, now - 100.0, 0.0), "at least 4 minutes apart")
	assert_false(AdRules.interstitial_due(5, now, opened, 0.0, now - 30.0), "not straight after a video")


func test_ad_ids() -> void:
	assert_true(AdRules.valid_app_id(Ads.TEST_APP_ID), "test app id")
	assert_true(AdRules.valid_unit_id(Ads.TEST_REWARDED_ID), "test rewarded id")
	assert_false(AdRules.valid_unit_id(Ads.TEST_APP_ID), "an app id is not a unit id")
	assert_false(AdRules.valid_app_id("ca-app-pub-123~1"), "malformed")
	# The project ships with Google's test IDs; the Play build swaps in real ones.
	assert_eq(Ads.unit_id("rewarded"), Ads.TEST_REWARDED_ID, "rewarded unit")
	assert_eq(Ads.unit_id("interstitial"), Ads.TEST_INTERSTITIAL_ID, "interstitial unit")
	assert_eq(str(ProjectSettings.get_setting("rsludo/ads/android_app_id")), Ads.TEST_APP_ID, "app id")
	assert_true(FileAccess.file_exists(ExportPluginPath), "export plugin is in the project")


func test_no_plugin_means_no_ads() -> void:
	Ads.reset_for_tests()
	assert_false(Ads.available(), "no plugin on desktop/web")
	assert_false(Ads.rewarded_ready(), "no video")
	var got: Array[int] = []
	Ads.watch_for_free_coins(func(amount: int) -> void: got.append(amount))
	assert_eq(got, [0] as Array[int], "free coins answer at once with 0")
	var went: Array[bool] = []
	for i in 5:
		Ads.count_finished_match()
	Ads.then_maybe_interstitial(func() -> void: went.append(true))
	assert_eq(went.size(), 1, "leaving the result screen is never held up")
	Ads.reset_for_tests()


func test_consent_then_sdk_then_preload() -> void:
	await _setup(false)
	_fake.consent_finished.emit(false, true, "")
	await tree.process_frame
	assert_false("initialize" in _fake.calls, "no SDK start without consent")
	assert_true(Ads.privacy_options_required, "privacy button shown when required")
	_fake.consent_finished.emit(true, false, "")
	await tree.process_frame
	assert_true("initialize" in _fake.calls, "SDK starts once ads may be requested")
	_fake.sdk_ready.emit()
	await tree.process_frame
	assert_true("loadRewarded" in _fake.calls and "loadInterstitial" in _fake.calls, "both ads load ahead")
	_teardown()


func test_free_coins_video_pays_once_watched() -> void:
	await _setup()
	_fake.rewarded_loaded.emit()
	await tree.process_frame
	assert_true(Ads.rewarded_ready(), "video ready")
	var got: Array[int] = []
	Ads.watch_for_free_coins(func(amount: int) -> void: got.append(amount))
	assert_true("showRewarded" in _fake.calls, "video shown")
	assert_false(Ads.rewarded_ready(), "not offered twice at once")
	_fake.rewarded_earned.emit("coins", 1)
	_fake.rewarded_closed.emit()
	await tree.process_frame
	assert_eq(got, [AdRules.FREE_COINS] as Array[int], "coins reported")
	assert_eq(AppState.coins - _coins_before, AdRules.FREE_COINS, "coins added to the purse")
	assert_eq(Ads.free_videos_left(), AdRules.FREE_PER_DAY - 1, "one fewer today")
	assert_eq(_fake.calls.count("loadRewarded"), 2, "next video loads")
	_teardown()


func test_closing_the_video_early_pays_nothing() -> void:
	await _setup()
	_fake.rewarded_loaded.emit()
	await tree.process_frame
	var got: Array[int] = []
	Ads.watch_to_double(40, false, func(amount: int) -> void: got.append(amount))
	_fake.rewarded_closed.emit()
	await tree.process_frame
	assert_eq(got, [0] as Array[int], "no reward")
	assert_eq(AppState.coins, _coins_before, "purse unchanged")
	assert_eq(Ads.double_videos_left(), AdRules.DOUBLE_PER_DAY, "not counted")
	_teardown()


func test_interstitial_waits_for_the_ad_to_close() -> void:
	await _setup()
	_fake.interstitial_loaded.emit()
	await tree.process_frame
	var went: Array[bool] = []
	var leave := func() -> void: went.append(true)
	Ads.then_maybe_interstitial(leave)
	assert_eq(went.size(), 1, "no ad before the 3rd match")
	for i in AdRules.INTERSTITIAL_EVERY:
		Ads.count_finished_match()
	Ads.then_maybe_interstitial(leave)
	assert_true("showInterstitial" in _fake.calls, "ad shown")
	assert_eq(went.size(), 1, "waits for the ad")
	_fake.interstitial_closed.emit()
	await tree.process_frame
	assert_eq(went.size(), 2, "goes on after the ad")
	_fake.interstitial_loaded.emit()
	await tree.process_frame
	for i in AdRules.INTERSTITIAL_EVERY:
		Ads.count_finished_match()
	Ads.then_maybe_interstitial(leave)
	assert_eq(_fake.calls.count("showInterstitial"), 1, "not again within 4 minutes")
	assert_eq(went.size(), 3, "went straight on")
	_teardown()


func test_result_screen_offers_double_coins_video() -> void:
	await _setup()
	_fake.rewarded_loaded.emit()
	await tree.process_frame
	var saved_config := AppState.match_config
	var saved_ranking := AppState.last_ranking.duplicate()
	var saved_online := AppState.last_match_online
	var saved_cup := AppState.last_match_tournament_id
	var saved_stats := AppState.profile_cloud_data()
	AppState.match_config = MatchConfig.create(ClassicMode.ID, 4, 3)
	AppState.last_ranking = [0, 1, 2, 3] as Array[int]
	AppState.last_match_online = false
	AppState.last_match_tournament_id = ""
	AppState.last_match_pending = true
	var screen: Node = load(SceneRouterScript.SCREENS["result"]).instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	var button := screen.find_child("DoubleCoins", true, false) as Button
	assert_not_null(button, "double coins button")
	if button != null:
		assert_true(button.visible, "shown while a video is ready")
	screen.queue_free()
	await tree.process_frame
	AppState.match_config = saved_config
	AppState.last_ranking = saved_ranking
	AppState.last_match_online = saved_online
	AppState.last_match_tournament_id = saved_cup
	AppState.games_played = int(saved_stats.games_played)
	AppState.games_won = int(saved_stats.games_won)
	AppState.match_history.assign(saved_stats.match_history)
	AppState._apply_rewards_data(saved_stats.rewards)
	_coins_before = AppState.coins
	_teardown()


func test_rewards_and_settings_show_ad_parts_only_with_the_plugin() -> void:
	Ads.reset_for_tests()
	var rewards: Node = load(SceneRouterScript.SCREENS["rewards"]).instantiate()
	tree.root.add_child(rewards)
	await tree.process_frame
	assert_true(rewards.find_child("FreeCoins", true, false) == null, "no video card without the plugin")
	rewards.queue_free()
	await tree.process_frame
	await _setup()
	_fake.consent_finished.emit(true, true, "")
	await tree.process_frame
	rewards = load(SceneRouterScript.SCREENS["rewards"]).instantiate()
	tree.root.add_child(rewards)
	await tree.process_frame
	assert_not_null(rewards.find_child("FreeCoins", true, false), "video card in the app")
	rewards.queue_free()
	var settings: Node = load(SceneRouterScript.SCREENS["settings"]).instantiate()
	tree.root.add_child(settings)
	await tree.process_frame
	var privacy := settings.find_child("AdPrivacy", true, false) as Button
	assert_not_null(privacy, "ad privacy button")
	if privacy != null:
		assert_true(privacy.visible, "shown when Google asks for it")
		privacy.pressed.emit()
		assert_true("showPrivacyOptions" in _fake.calls, "opens Google's form")
	settings.queue_free()
	await tree.process_frame
	_teardown()
