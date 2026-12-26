extends "res://tests/test_case.gd"
## The coin shop: designs (dice and pawns), the account's wallet and coin packs.

const SceneRouterScript := preload("res://scripts/autoload/scene_router.gd")

var _saved: Dictionary = {}


func _keep() -> void:
	_saved = {"profile": AppState.profile_cloud_data(), "account": OnlineService.account.duplicate(), "bought": AppState.bought_coins}
	AppState._apply_rewards_data({})
	AppState.bought_coins = 0
	OnlineService.account = {}


func _restore() -> void:
	AppState._apply_rewards_data(_saved.profile.rewards)
	AppState.bought_coins = int(_saved.bought)
	OnlineService.account = _saved.account
	AppState.save_profile()


func test_catalog() -> void:
	for kind in ["dice", "pawn"]:
		var list: Array = Rewards.DICE_STYLES if kind == "dice" else Rewards.PAWN_STYLES
		var ids := {}
		for entry in list:
			assert_false(ids.has(entry.id), "%s ids are unique" % kind)
			ids[entry.id] = true
			assert_true(int(entry.price) >= 0, "price")
			assert_eq(Rewards.design(kind, str(entry.id)), entry, "design() finds %s" % entry.id)
		assert_eq(int(Rewards.design(kind, "classic").price), 0, "classic is free")
	assert_true(Rewards.design("pawn", "rocket").is_empty(), "unknown design")
	assert_true(Rewards.design("hat", "crown").is_empty(), "unknown kind")
	assert_eq(int(Rewards.coin_pack("coins_1200").coins), 1200, "coin pack")
	assert_true(Rewards.coin_pack("coins_free").is_empty(), "unknown pack")


func test_device_purchases_take_the_price() -> void:
	_keep()
	AppState.coins = 1300
	assert_true(AppState.buy_design_on_device("pawn", "crown"), "bought")
	assert_eq(AppState.coins, 100, "price taken")
	assert_eq(AppState.pawn_style, "crown", "put on")
	assert_true(AppState.owns_design("pawn", "crown"), "owned")
	assert_true(AppState.buy_design_on_device("pawn", "classic"), "classic is free")
	assert_true(AppState.buy_design_on_device("pawn", "crown"), "owned designs are free to put on again")
	assert_eq(AppState.coins, 100, "nothing taken the second time")
	assert_false(AppState.buy_design_on_device("pawn", "rocket"), "unknown design")
	# Saved with the profile, so it travels with the cloud save.
	var data := AppState.profile_cloud_data()
	AppState._apply_rewards_data({})
	assert_eq(AppState.pawn_style, "classic", "cleared")
	AppState._apply_rewards_data(data.rewards)
	assert_eq(AppState.pawn_style, "crown", "pawn design restored")
	assert_true("crown" in AppState.owned_pawns, "owned pawns restored")
	_restore()


func test_wallet_from_the_server() -> void:
	_keep()
	AppState.coins = 250
	AppState.apply_wallet({"bought": 1200, "owned": {"dice": ["classic", "gold"], "pawn": ["classic", "halo", "nonsense"]}, "equipped": {"dice": "gold", "pawn": "halo"}})
	assert_eq(AppState.bought_coins, 1200, "bought coins")
	assert_eq(AppState.total_coins(), 1450, "earned and bought together")
	assert_eq(AppState.dice_style, "gold", "dice in use")
	assert_eq(AppState.pawn_style, "halo", "pawn in use")
	assert_false("nonsense" in AppState.owned_pawns, "unknown designs are ignored")
	AppState.spend_earned(100)
	assert_eq(AppState.coins, 150, "earned part of a server purchase")
	AppState.spend_earned(999)
	assert_eq(AppState.coins, 0, "never below zero")
	AppState.clear_wallet()
	assert_eq(AppState.bought_coins, 0, "signed out: bought coins stay with the account")
	_restore()


func test_shop_screen_for_a_guest() -> void:
	_keep()
	AppState.coins = 700
	var shop: Node = load(SceneRouterScript.SCREENS["shop"]).instantiate()
	tree.root.add_child(shop)
	await tree.process_frame
	assert_false(PlayBilling.is_supported(), "no Google Play in tests")
	assert_true(str(shop.call("packs_blocked_reason")).contains("Android app"), "coin packs are in the Android app")
	var pawn_tiles := 0
	for node in shop.find_children("pawn_*", "Button", true, false):
		pawn_tiles += 1
	assert_eq(pawn_tiles, Rewards.PAWN_STYLES.size(), "every pawn design is shown")
	shop.call("choose_design", "pawn", "shades")
	assert_eq(AppState.pawn_style, "shades", "bought on this device")
	assert_eq(AppState.coins, 0, "price taken")
	shop.call("choose_design", "pawn", "crown")
	assert_eq(AppState.pawn_style, "shades", "too expensive: nothing changes")
	var texts := ""
	for label in shop.find_children("*", "Label", true, false):
		texts += (label as Label).text + "\n"
	for words in ["earn money", "win money", "cash prize", "real money"]:
		assert_false(texts.to_lower().contains(words), "no '%s' wording" % words)
	shop.queue_free()
	await tree.process_frame
	_restore()


func test_pawn_designs_draw() -> void:
	var holder := Node2D.new()
	tree.root.add_child(holder)
	for entry in Rewards.PAWN_STYLES:
		var pawn := PawnToken.new()
		pawn.seat = 2
		pawn.radius = 30.0
		pawn.style = str(entry.id)
		holder.add_child(pawn)
	await tree.process_frame
	await tree.process_frame
	assert_eq(holder.get_child_count(), Rewards.PAWN_STYLES.size(), "every design drew")
	var board := BoardView.new()
	tree.root.add_child(board)
	board.setup([0, 2] as Array[int])
	board.set_pawn_styles({0: "crown"})
	await tree.process_frame
	var styles := {}
	for child in board.get_children():
		if child is PawnToken:
			styles[(child as PawnToken).style] = true
	assert_true(styles.has("crown") and styles.has("classic"), "board shows the design on its seat only")
	board.queue_free()
	holder.queue_free()
	await tree.process_frame
