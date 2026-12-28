extends "res://tests/test_case.gd"
## Board themes bought with coins (Rewards.BOARD_THEMES, BoardTheme).

const SceneRouterScript := preload("res://scripts/autoload/scene_router.gd")
var _saved: Dictionary


func _keep() -> void:
	_saved = AppState.profile_cloud_data()
	AppState._apply_rewards_data({"owned_boards": ["classic"]})


func _restore() -> void:
	AppState._apply_rewards_data(_saved.rewards)
	AppState.save_profile()


func _contrast(a: Color, b: Color) -> float:
	var la := a.srgb_to_linear().get_luminance() + 0.05
	var lb := b.srgb_to_linear().get_luminance() + 0.05
	return maxf(la, lb) / minf(la, lb)


func test_every_theme_is_complete_and_readable() -> void:
	for entry in Rewards.BOARD_THEMES:
		var look := BoardTheme.colors(entry.id)
		for part in BoardTheme.CLASSIC:
			assert_true(look.has(part), "%s has %s" % [entry.id, part])
		assert_eq((look.squares as Array).size(), 5)
		assert_true(_contrast(look.star, look.tile) > 2.0, "%s: safe stars stand out (%.1f)" % [entry.id, _contrast(look.star, look.tile)])
		for square in look.squares:
			assert_true(_contrast(look.number, square) > 4.5, "%s: square numbers can be read" % entry.id)
	assert_eq(BoardTheme.colors("unknown"), BoardTheme.CLASSIC)


func test_buying_and_using_a_theme() -> void:
	_keep()
	AppState.coins = 700
	assert_false(AppState.use_board_theme("night"), "too expensive")
	assert_true(AppState.use_board_theme("wood"))
	assert_eq([AppState.coins, AppState.board_theme], [100, "wood"])
	assert_true(AppState.use_board_theme("classic") and AppState.use_board_theme("wood"), "switching is free")
	assert_eq(AppState.coins, 100)
	assert_false(AppState.use_board_theme("nonexistent"))
	var data: Dictionary = JSON.parse_string(JSON.stringify(AppState._rewards_data()))
	AppState._apply_rewards_data({"owned_boards": []})
	assert_eq(AppState.board_theme, "classic")
	AppState._apply_rewards_data(data)
	assert_eq(AppState.board_theme, "wood", "kept with the account")
	data.erase("owned_boards")
	data.erase("board_theme")
	AppState._apply_rewards_data(data)
	assert_eq(AppState.board_theme, "wood", "an older app's save does not take it away")
	_restore()


func test_matches_and_the_shop_use_the_theme() -> void:
	_keep()
	AppState.coins = 1000
	var shop: Node = load(SceneRouterScript.SCREENS["rewards"]).instantiate()
	tree.root.add_child(shop)
	await tree.process_frame
	(shop.find_child("Board_ice", true, false) as Button).pressed.emit()
	assert_eq([AppState.board_theme, AppState.coins], ["ice", 0], "one tap buys and uses it")
	shop.queue_free()
	for mode in [ClassicMode.ID, SnakesLaddersMode.ID]:
		AppState.match_config = MatchConfig.create(mode, 2)
		var screen: Node = load(SceneRouterScript.SCREENS["game" if mode == ClassicMode.ID else "snl_game"]).instantiate()
		tree.root.add_child(screen)
		await tree.process_frame
		assert_eq(screen.get("board").get("_look"), BoardTheme.colors("ice"), mode)
		screen.queue_free()
		await tree.process_frame
	AppState.clear_saved_match()
	AppState.match_config = MatchConfig.create(ClassicMode.ID, 4)
	_restore()
