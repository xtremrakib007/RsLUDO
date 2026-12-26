extends "res://tests/test_case.gd"
## The coin shop: tokens and dice designs, the account's wallet and coin packs.

const SceneRouterScript := preload("res://scripts/autoload/scene_router.gd")

var _saved: Dictionary = {}


func _keep() -> void:
	_saved = {"profile": AppState.profile_cloud_data(), "account": OnlineService.account.duplicate(), "bought": AppState.bought_coins}
	AppState._apply_rewards_data({"owned_tokens": [], "token_look": "classic"})
	AppState.bought_coins = 0
	OnlineService.account = {}


func _restore() -> void:
	AppState._apply_rewards_data(_saved.profile.rewards)
	AppState.bought_coins = int(_saved.bought)
	OnlineService.account = _saved.account
	AppState.save_profile()


func test_catalog() -> void:
	for kind in ["dice", "token", "board"]:
		var list: Array = Rewards.DICE_STYLES if kind == "dice" else Rewards.BOARD_THEMES if kind == "board" else Rewards.TOKENS
		var ids := {}
		for entry in list:
			assert_false(ids.has(entry.id), "%s ids are unique" % kind)
			ids[entry.id] = true
			assert_true(int(entry.price) >= 0, "price")
			assert_eq(Rewards.design(kind, str(entry.id)), entry, "design() finds %s" % entry.id)
		assert_eq(int(Rewards.design(kind, "classic").price), 0, "classic is free")
	assert_true(Rewards.design("token", "rocket").is_empty(), "unknown design")
	assert_true(Rewards.design("hat", "king").is_empty(), "unknown kind")
	assert_eq(int(Rewards.coin_pack("coins_1200").coins), 1200, "coin pack")
	assert_true(Rewards.coin_pack("coins_free").is_empty(), "unknown pack")


func test_device_purchases_take_the_price() -> void:
	_keep()
	AppState.coins = 1300
	assert_true(AppState.buy_design_on_device("token", "astronaut"), "bought")
	assert_eq(AppState.coins, 100, "price taken")
	assert_eq(AppState.token_look, "astronaut", "put on")
	assert_true(AppState.owns_design("token", "astronaut"), "owned")
	assert_true(AppState.buy_design_on_device("token", "classic"), "classic is free")
	assert_true(AppState.buy_design_on_device("token", "astronaut"), "owned designs are free to put on again")
	assert_eq(AppState.coins, 100, "nothing taken the second time")
	assert_false(AppState.buy_design_on_device("token", "rocket"), "unknown design")
	assert_true(AppState.use_token("classic"), "the token picker still works for guests")
	assert_eq(AppState.token_look, "classic", "picked")
	# Saved with the profile, so it travels with the cloud save.
	AppState.buy_design_on_device("token", "astronaut")
	var data := AppState.profile_cloud_data()
	AppState._apply_rewards_data({"owned_tokens": [], "token_look": "classic"})
	assert_eq(AppState.token_look, "classic", "cleared")
	AppState._apply_rewards_data(data.rewards)
	assert_eq(AppState.token_look, "astronaut", "token restored")
	assert_true("astronaut" in AppState.owned_tokens, "owned tokens restored")
	_restore()


func test_wallet_from_the_server() -> void:
	_keep()
	AppState.coins = 250
	AppState.apply_wallet({"bought": 1200, "owned": {"dice": ["classic", "gold"], "token": ["classic", "wizard", "nonsense"]}, "equipped": {"dice": "gold", "token": "wizard"}})
	assert_eq(AppState.bought_coins, 1200, "bought coins")
	assert_eq(AppState.total_coins(), 1450, "earned and bought together")
	assert_eq(AppState.dice_style, "gold", "dice in use")
	assert_eq(AppState.token_look, "wizard", "token in use")
	assert_false("nonsense" in AppState.owned_tokens, "unknown designs are ignored")
	AppState.spend_earned(100)
	assert_eq(AppState.coins, 150, "earned part of a server purchase")
	AppState.spend_earned(999)
	assert_eq(AppState.coins, 0, "never below zero")
	AppState.clear_wallet()
	assert_eq(AppState.bought_coins, 0, "signed out: bought coins stay with the account")
	_restore()


func test_shop_screen_for_a_guest() -> void:
	_keep()
	AppState.coins = 900
	var shop: Node = load(SceneRouterScript.SCREENS["shop"]).instantiate()
	tree.root.add_child(shop)
	await tree.process_frame
	assert_false(PlayBilling.is_supported(), "no Google Play in tests")
	assert_true(str(shop.call("packs_blocked_reason")).contains("Android app"), "coin packs are in the Android app")
	var token_tiles := 0
	for node in shop.find_children("token_*", "Button", true, false):
		token_tiles += 1
	assert_eq(token_tiles, Rewards.TOKENS.size(), "every token is shown")
	shop.call("choose_design", "token", "ninja")
	assert_eq(AppState.token_look, "ninja", "bought on this device")
	assert_eq(AppState.coins, 100, "price taken")
	shop.call("choose_design", "token", "robot")
	assert_eq(AppState.token_look, "ninja", "too expensive: nothing changes")
	var texts := ""
	for label in shop.find_children("*", "Label", true, false):
		texts += (label as Label).text + "\n"
	for words in ["earn money", "win money", "cash prize", "real money"]:
		assert_false(texts.to_lower().contains(words), "no '%s' wording" % words)
	shop.queue_free()
	await tree.process_frame
	_restore()
