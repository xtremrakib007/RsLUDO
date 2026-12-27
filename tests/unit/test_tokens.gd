extends "res://tests/test_case.gd"
## Tokens: how your pawns look, bought with coins, on this phone and online.

const SceneRouterScript := preload("res://scripts/autoload/scene_router.gd")

var _keep: Array = []


func _start(coins: int) -> void:
	_keep = [AppState.coins, AppState.owned_tokens, AppState.token_look, AppState.match_config]
	AppState.coins = coins
	AppState.owned_tokens = ["classic"]
	AppState.token_look = "classic"


func _finish() -> void:
	AppState.coins = _keep[0]
	AppState.owned_tokens = _keep[1]
	AppState.token_look = _keep[2]
	AppState.match_config = _keep[3]
	AppState.save_profile()


func test_buying_and_changing_tokens() -> void:
	_start(600)
	assert_false(AppState.use_token("ninja"), "800 coins needed")
	assert_eq(AppState.token_look, "classic")
	assert_true(AppState.use_token("king"))
	assert_eq(AppState.coins, 100)
	assert_true(AppState.use_token("classic"))
	assert_true(AppState.use_token("king"), "owned tokens are free to change to")
	assert_eq(AppState.coins, 100)
	assert_false(AppState.use_token("made_up"))
	_finish()


func test_tokens_are_saved_and_older_saves_keep_them() -> void:
	_start(600)
	AppState.use_token("king")
	var data: Dictionary = AppState.call("_rewards_data")
	AppState.owned_tokens = ["classic"]
	AppState.token_look = "classic"
	AppState.call("_apply_rewards_data", data)
	assert_eq(AppState.token_look, "king")
	data.erase("owned_tokens")
	data.erase("token_look")
	AppState.call("_apply_rewards_data", data)
	assert_eq(AppState.owned_tokens, ["classic", "king"], "a save from an older app takes nothing away")
	AppState.call("_apply_rewards_data", {"owned_tokens": ["classic"], "token_look": "robot"})
	assert_eq(AppState.token_look, "classic", "a token you do not own is not worn")
	_finish()


func test_picker_shows_first_and_buys_with_the_button() -> void:
	_start(600)
	var host := Control.new()
	tree.root.add_child(host)
	var popup := TokenPicker.open(host)
	var action: Button = popup.find_child("TokenAction", true, false)
	assert_true(action.disabled, "already wearing Classic")
	(popup.find_child("TokenKing", true, false) as Button).pressed.emit()
	assert_eq(AppState.token_look, "classic", "a tap on a token spends nothing")
	assert_eq(action.text, "BUY FOR 500 COINS")
	(popup.find_child("TokenNinja", true, false) as Button).pressed.emit()
	assert_eq(action.text, "200 MORE COINS NEEDED")
	assert_true(action.disabled)
	(popup.find_child("TokenKing", true, false) as Button).pressed.emit()
	action.pressed.emit()
	assert_eq(AppState.token_look, "king")
	assert_eq(action.text, "IN USE")
	host.queue_free()
	await tree.process_frame
	_finish()


func test_only_your_pawns_wear_your_token_on_this_phone() -> void:
	_start(600)
	AppState.use_token("king")
	AppState.match_config = MatchConfig.create(ClassicMode.ID, 2, 1)
	var screen: Node = load(SceneRouterScript.SCREENS["game"]).instantiate()
	tree.root.add_child(screen)
	await tree.process_frame
	var board: BoardView = screen.get("board")
	assert_eq(board.pawn_node(0, 0).look, "king")
	assert_eq(board.pawn_node(2, 0).look, "classic")
	screen.queue_free()
	await tree.process_frame
	_finish()


func test_online_players_wear_their_own_tokens() -> void:
	_start(600)
	AppState.use_token("king")
	var old_id := OnlineService.player_id
	OnlineService.player_id = "me"
	var players := [{"player_id": "me", "display_name": "Me", "seat": 0, "look": "classic"}, {"player_id": "b", "display_name": "Bo", "seat": 1, "look": "panda"}, {"player_id": "c", "display_name": "Cy", "seat": 2}]
	OnlineService.enter_match({"player_count": 3, "players": players})
	assert_eq(AppState.match_config.looks(), {0: "king", 1: "panda", 2: "classic"}, "older apps and servers send none")
	OnlineService.player_id = old_id
	OnlineService.active_match = false
	OnlineService.local_seat = -1
	OnlineService.room_snapshot = {}
	OnlineService.call("_set_in_room", false)
	_finish()


func test_every_token_can_be_drawn_in_every_state() -> void:
	var host := Control.new()
	tree.root.add_child(host)
	for entry in Rewards.TOKENS + [{"id": "from_a_newer_app"}]:
		for state in 4:
			var pawn := PawnToken.new()
			pawn.seat = state
			pawn.look = str(entry.id)
			pawn.knocked_out = state == 1
			pawn.face = PawnToken.Face.LAUGH if state == 2 else PawnToken.Face.NORMAL
			pawn.walk_t = 0.5 if state == 3 else 0.0
			host.add_child(pawn)
	await tree.process_frame
	assert_eq(host.get_child_count(), (Rewards.TOKENS.size() + 1) * 4)
	host.queue_free()
	await tree.process_frame
