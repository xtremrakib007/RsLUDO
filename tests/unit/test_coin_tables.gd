extends "res://tests/test_case.gd"
## Coin tables: an entry for matches against random players, and the winner's prize.

const SceneRouterScript := preload("res://scripts/autoload/scene_router.gd")
const OnlineScreenScript := preload("res://scripts/ui/screens/online_screen.gd")
const ResultScreenScript := preload("res://scripts/ui/screens/result_screen.gd")

var _keep: Array = []


func _start(coins: int, signed_in: bool = true) -> void:
	_keep = [AppState.coins, AppState.booked_moves, OnlineService.account, OnlineService.coin_entries, OnlineService.picked_entry, OnlineService.guest_chosen]
	AppState.coins = coins
	AppState.booked_moves = []
	OnlineService.account = {"account_id": "me", "display_name": "Me"} if signed_in else {}
	OnlineService.coin_entries = [100, 500, 1000]
	OnlineService.picked_entry = 0
	OnlineService.guest_chosen = true


func _finish() -> void:
	AppState.coins = _keep[0]
	AppState.booked_moves = _keep[1]
	OnlineService.account = _keep[2]
	OnlineService.coin_entries = _keep[3]
	OnlineService.picked_entry = _keep[4]
	OnlineService.guest_chosen = _keep[5]
	AppState.pending_play = {}
	AppState.pending_online_action = {}
	AppState.save_profile()


func _open(screen_id: String) -> Node:
	var screen: Node = load(SceneRouterScript.SCREENS[screen_id]).instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	await tree.process_frame
	return screen


func _close(screen: Node) -> void:
	screen.queue_free()
	await tree.process_frame


func test_prizes_match_the_server() -> void:
	assert_eq(Rewards.entry_prizes(500, 2), {"first": 1000, "second": 0})
	assert_eq(Rewards.entry_prizes(500, 3), {"first": 1000, "second": 500})
	assert_eq(Rewards.entry_prizes(1000, 4), {"first": 3000, "second": 1000})


func test_entries_and_prizes_are_booked_once() -> void:
	_start(700)
	assert_eq(AppState.book_coin_moves([{"id": "m1:entry", "coins": -500}]), ["m1:entry"])
	assert_eq(AppState.coins, 200)
	assert_eq(AppState.book_coin_moves([{"id": "m1:entry", "coins": -500}, {"id": "m1:prize", "coins": 1000}]), ["m1:entry", "m1:prize"], "a repeat is confirmed again")
	assert_eq(AppState.coins, 1200, "but changes nothing")
	var data: Dictionary = AppState.call("_rewards_data")
	AppState.booked_moves = []
	AppState.call("_apply_rewards_data", data)
	AppState.book_coin_moves([{"id": "m1:prize", "coins": 1000}])
	assert_eq(AppState.coins, 1200, "the saved coins remember what they include")
	_finish()


func test_who_can_pay_an_entry() -> void:
	_start(400)
	assert_eq(OnlineService.entry_problem(0), "")
	assert_eq(OnlineService.entry_problem(100), "")
	assert_eq(OnlineService.entry_problem(500), "You need 100 more coins for this entry.")
	assert_eq(OnlineService.entry_problem(250), "That entry is not available.")
	OnlineService.account = {}
	assert_eq(OnlineService.entry_problem(100), "Sign in to play for coins.")
	_finish()


func test_online_tiles_play_for_the_picked_entry() -> void:
	_start(600)
	var screen := await _open("online")
	var picker: EntryPicker = screen.find_child("EntryPicker", true, false)
	assert_true(picker.visible)
	(picker.find_child("Entry1000", true, false) as Button).pressed.emit()
	assert_eq(OnlineService.picked_entry, 0, "too expensive")
	(picker.find_child("Entry500", true, false) as Button).pressed.emit()
	assert_eq(OnlineService.picked_entry, 500)
	var tiles: Dictionary = screen.get("_player_tiles")
	assert_eq((tiles["4"].find_child("Subtitle", true, false) as Label).text, "Win 1,500 coins")
	assert_eq((tiles["team_up"].find_child("Subtitle", true, false) as Label).text, "2 vs 2, free")
	assert_eq(OnlineScreenScript.next_action("4", "kill", 500), {"kind": "quick", "count": 4, "team": false, "kill_game": true, "entry": 500})
	assert_eq(OnlineScreenScript.next_action("team_up", "classic", 500), {"kind": "quick", "count": 4, "team": true}, "Team Up is free")
	AppState.coins = 50
	picker.refresh()
	assert_eq(OnlineService.picked_entry, 0, "back to free when you cannot pay")
	await _close(screen)
	_finish()


func test_hidden_when_the_server_offers_no_tables() -> void:
	_start(600)
	OnlineService.coin_entries = []
	var screen := await _open("online")
	assert_false((screen.find_child("EntryPicker", true, false) as Control).visible)
	await _close(screen)
	_finish()


func test_play_picker_entry_only_against_random_players() -> void:
	_start(600)
	AppState.pending_play = {"kind": PlayChoices.ONLINE, "count": 4}
	var screen := await _open("play")
	var picker: EntryPicker = screen.find_child("EntryPicker", true, false)
	picker.pick(100)
	assert_eq((picker.find_child("EntryNote", true, false) as Label).text, "Winner gets 300 coins, second gets 100 back. Entries use coins earned by playing, never bought ones, and coins can't be cashed out.")
	screen.call("set_team", true)
	assert_false(picker.visible, "Team Up is free")
	screen.call("set_team", false)
	screen.call("start")
	assert_eq(int(AppState.pending_online_action.get("entry", 0)), 100)
	await _close(screen)
	assert_false(PlayChoices.start_action(PlayChoices.FRIENDS, "classic", 4, false, 100).has("entry"), "rooms with friends are free")
	assert_false(PlayChoices.start_action(PlayChoices.OFFLINE, "classic", 4, false, 100).has("entry"))
	_finish()


func test_search_and_result_lines() -> void:
	var room := {"player_count": 4, "players": [], "entry": 500, "prizes": {"first": 1500, "second": 500}}
	assert_eq(OnlineScreenScript.game_line(room), "4 players  •  Classic\nEntry 500 coins, paid when the match starts\nWinner gets 1,500")
	assert_eq(ResultScreenScript.table_text({"entry": 500, "prize": 1500}), "Table prize: +1500 coins")
	assert_eq(ResultScreenScript.table_text({"entry": 500, "prize": 500}), "Your entry of 500 coins came back")
	assert_eq(ResultScreenScript.table_text({"entry": 500, "prize": 0}), "Entry: -500 coins")
	assert_eq(ResultScreenScript.table_text({"entry": 0, "prize": 0}), "")
