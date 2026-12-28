extends "res://tests/test_case.gd"
## Sharing a win as a picture (WinCard, ShareWinPopup, PictureShare).

const SceneRouterScript := preload("res://scripts/autoload/scene_router.gd")


class FakePlugin:
	extends Object
	var got: Array = []

	func sharePicture(png: PackedByteArray, text: String, title: String) -> bool:
		got = [png, text, title]
		return true


func _config(bots: int, team := false) -> MatchConfig:
	var config := MatchConfig.create(ClassicMode.ID, 4, bots)
	config.team_mode = team
	for seat in 4:
		config.player_at_seat(seat).display_name = ["Sam", "Mina", "Rafi", "Tara"][seat]
	return config


func test_only_your_own_win_can_be_shared() -> void:
	var solo := _config(3)
	assert_true(WinCard.is_win(solo, [0, 1, 2, 3] as Array[int], true), "you won")
	assert_false(WinCard.is_win(solo, [1, 0, 2, 3] as Array[int], true), "somebody else won")
	assert_true(WinCard.is_win(_config(0), [2, 0, 1, 3] as Array[int], false), "pass and play: any person")
	assert_false(WinCard.is_win(solo, [2, 0, 1, 3] as Array[int], false), "never a bot")
	assert_false(WinCard.is_win(null, [] as Array[int], true))
	var team := _config(3, true)
	assert_true(WinCard.is_win(team, [2, 1, 0, 3] as Array[int], true), "your partner got home first")
	assert_eq(WinCard.headline(team, [2, 1, 0, 3] as Array[int], true), "SAM WINS!", "still your picture")


func test_the_words_name_nobody_else() -> void:
	var text := WinCard.message(_config(3), [0, 1, 2, 3] as Array[int], true, "https://example.com/")
	assert_true(text.begins_with("I won a 4 player match"), text)
	assert_true(text.ends_with("https://example.com/"), text)
	for other in ["Mina", "Rafi", "Tara"]:
		assert_false(text.contains(other), "no %s" % other)


func test_share_button_opens_the_picture_and_the_share_sheet() -> void:
	var saved := [AppState.match_config, AppState.last_ranking, AppState.last_match_online, AppState.last_match_pending]
	AppState.match_config = _config(3)
	AppState.last_match_online = false
	AppState.last_match_pending = false
	for won in [false, true]:
		AppState.last_ranking.assign([0, 1, 2, 3] if won else [1, 0, 2, 3])
		var screen: Node = load(SceneRouterScript.SCREENS["result"]).instantiate()
		tree.root.add_child(screen)
		await tree.process_frame
		var button := screen.find_child("ShareWin", true, false) as Button
		assert_eq(button != null, won, "button only after a win")
		if button != null:
			button.pressed.emit()
			await tree.process_frame
			var popup := screen.find_child("ShareWinPopup", true, false) as ShareWinPopup
			var share := popup.find_child("ShareNow", true, false) as Button
			assert_true(share.disabled, "nothing to share before the picture is ready")
			popup.show_picture(Image.create(8, 10, false, Image.FORMAT_RGBA8))
			assert_false(share.disabled)
			var plugin := FakePlugin.new()
			PictureShare.plugin = plugin
			share.pressed.emit()
			PictureShare.plugin = null
			assert_eq((plugin.got[0] as PackedByteArray).slice(1, 4).get_string_from_ascii(), "PNG")
			assert_true(str(plugin.got[1]).contains("I won"), "the words go along")
			assert_true(popup.is_queued_for_deletion(), "closes after sharing")
			plugin.free()
		screen.queue_free()
		await tree.process_frame
	AppState.match_config = saved[0]
	AppState.last_ranking = saved[1]
	AppState.last_match_online = saved[2]
	AppState.last_match_pending = saved[3]
