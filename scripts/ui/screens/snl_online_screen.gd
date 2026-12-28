extends "res://scripts/ui/screens/game_screen.gd"
## Online Snakes & Ladders. Turns, countdown, chat, voice, reconnecting and leaving are
## the online Ludo screen's; only the board, and what happens on it, is different.
## `local_match` keeps the turn (whose, places); the pawns' squares are in `squares`.

var snl_board: SnlBoardView
var squares: SnlState


func _subtitle() -> String:
	var title := _board_data().title
	return super._subtitle().replace("server dice", "%s board" % title)


## The board this match is played on: the server sends it with every state.
func _board_data() -> SnlBoard:
	var state: Variant = OnlineService.room_snapshot.get("state", {})
	var data: Variant = state.get("board", {}) if state is Dictionary else {}
	if not data is Dictionary or (data as Dictionary).is_empty():
		return SnlBoards.get_board("classic")
	return SnlBoard.create(str(data.get("id", "")), str(data.get("title", "")), "", _int_pairs(data.get("ladders", {})), _int_pairs(data.get("snakes", {})))


static func _int_pairs(value: Variant) -> Dictionary:
	var out := {}
	if value is Dictionary:
		for key in value:
			out[int(key)] = int(value[key])
	return out


func _build_board() -> void:
	if squares == null:
		squares = SnlState.create(_config.seats())
	# Your card and dice are at the bottom left, as in Ludo. The board itself stays upright.
	if OnlineService.local_seat >= 0:
		_view_turns = BoardView.turns_to_bottom_left(OnlineService.local_seat)
	content.add_child(_players_row(true))
	snl_board = SnlBoardView.new()
	snl_board.looks = _config.looks()
	snl_board.setup(_board_data(), _config.seats())
	snl_board.set_theme_look(AppState.board_theme)
	AudioManager.prepare_victory()
	content.add_child(snl_board)
	content.add_child(_players_row(false))


func _sync_board() -> void:
	snl_board.sync(squares)


func _set_selectable(_ids: Array[Vector2i]) -> void:
	pass


func _pausable() -> Node:
	return snl_board


func _fit_board() -> void:
	if snl_board == null or size.x <= 0.0 or size.y <= 0.0:
		return
	_fit_content_to_board(snl_board.fit_into(_board_space(snl_board)))


func _apply_online_snapshot(snapshot: Dictionary) -> void:
	super._apply_online_snapshot(snapshot)
	if snapshot.is_empty():
		return
	squares = SnlState.create(local_match.state.seats)
	var positions: Dictionary = snapshot.get("positions", {}) if snapshot.get("positions") is Dictionary else {}
	for seat in squares.seats:
		squares.set_position(seat, int(positions.get(str(seat), positions.get(seat, SnlState.OFF_BOARD))))


func _play_events(events: Array[GameEvent]) -> void:
	await SnlPlayback.play(self, snl_board, squares, events)


func _panel_status(seat: int) -> String:
	if seat in _forfeited or _away.has(seat):
		return super._panel_status(seat)
	return SnlPlayback.status_text(squares, seat)
