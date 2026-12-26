extends MatchScreen
## Snakes & Ladders (pass and play). Tap the dice; the pawn walks, then climbs a
## ladder or slides down a snake if it stopped on one. There is never a choice
## to make, so no pawn tapping is needed.

var board: SnlBoardView
var snl_match: SnlMatch
var _bot_rng := RandomNumberGenerator.new()


func build() -> void:
	_setup_match(SnakesLaddersMode.ID)
	snl_match = SnlMatch.new(_config)
	if not AppState.resume_match.is_empty():
		var restored := MatchSave.restore_snl_state(AppState.resume_match, _config)
		if restored != null:
			snl_match.state = restored
	AppState.resume_match = {}

	content.add_child(_corner_row(0, 1))
	board = SnlBoardView.new()
	board.setup(snl_match.board, _config.seats())
	board.set_pawn_styles(_pawn_styles())
	content.add_child(board)
	content.add_child(_corner_row(3, 2))
	content.add_child(_dice_panel())

	_finish_setup()
	resized.connect(_fit_board)
	_fit_board()
	# Visual density is applied after build(); size the board again once it has been.
	call_deferred("_fit_board")
	board.sync(snl_match.state)
	_refresh_ui()
	_bot_rng.randomize()
	_maybe_bot_roll()


func _subtitle() -> String:
	return "%s - %d players" % [snl_match_board_title(), _config.player_count()]


func snl_match_board_title() -> String:
	return SnlBoards.get_board(_config.board_id).title


func _fit_board() -> void:
	if board == null or size.x <= 0.0 or size.y <= 0.0:
		return
	# As tall as the board's width allows, up to the room the rest of the HUD leaves.
	var space := _board_space(board)
	var height := minf(space.x / SnlBoard.SIZE * (SnlBoard.SIZE + SnlBoardView.START_ROWS), space.y)
	board.custom_minimum_size = Vector2(0, maxf(220.0, floorf(height)))
	_fit_content_to_board(floorf(height / (SnlBoard.SIZE + SnlBoardView.START_ROWS) * SnlBoard.SIZE))


func _pausable() -> Node:
	return board


func _on_dice_pressed() -> void:
	if _config.is_bot(snl_match.state.current_seat()):
		return
	_roll_turn()


func _roll_turn() -> void:
	if _busy or is_paused() or snl_match.state.phase != SnlState.Phase.AWAITING_ROLL:
		return
	_busy = true
	_stop_dice_pulse()
	AudioManager.start_dice_roll()
	var events := snl_match.roll()
	await _animate_dice(snl_match.state.last_roll)
	AudioManager.stop_dice_roll()
	AudioManager.play_dice_land(snl_match.state.last_roll)
	await _play_events(events)
	_busy = false
	_refresh_ui()
	if snl_match.state.phase == SnlState.Phase.GAME_OVER:
		_finish_match(snl_match.ranking())
	else:
		_maybe_bot_roll()


func _maybe_bot_roll() -> void:
	if snl_match.state.phase == SnlState.Phase.AWAITING_ROLL and _config.is_bot(snl_match.state.current_seat()):
		_busy = true
		_hint_label.text = "Bot is thinking..."
		await _wait(_bot_pause(_bot_rng.randf_range(0.55, 1.0)))
		_busy = false
		_roll_turn()
	else:
		_start_dice_pulse()


func _play_events(events: Array[GameEvent]) -> void:
	for event in events:
		var d := event.data
		match event.type:
			GameEvent.Type.PAWN_MOVED:
				await board.animate_walk(d["seat"], d["from"], d["to"])
			GameEvent.Type.LADDER_CLIMB:
				AudioManager.play_ladder()
				_show_banner("Ladder! Up to %d" % d["to"], Palette.ACCENT)
				await _wait(0.25)
				await board.animate_climb(d["seat"], d["to"])
			GameEvent.Type.SNAKE_SLIDE:
				AudioManager.play_snake()
				_show_banner("GULP! Down to %d" % d["to"], Palette.SNAKE_BODY)
				await board.animate_slide(d["seat"], d["from"], d["to"])
			GameEvent.Type.PLAYER_FINISHED:
				AudioManager.play_win()
				_show_banner("%s reached 100 - %s place!" % [_name(d["seat"]), place_name(int(d.get("place", 1)))], Palette.seat_color(d["seat"]))
				Fx.confetti(self, 2.2, 50)
				await CaptureAnimator.celebrate(board, board.pawn_node(d["seat"]), board.cell_size())
				await _wait(0.4)
			GameEvent.Type.EXTRA_TURN:
				_show_banner("Roll again!", Palette.ACCENT)
				await _wait(0.35)
			GameEvent.Type.NO_MOVES:
				_show_banner("Need exactly %d to reach 100" % (SnlBoard.LAST_SQUARE - snl_match.state.position_of(d["seat"])), Palette.TEXT_MUTED)
				await _wait(0.8)
			GameEvent.Type.THREE_SIXES:
				_show_banner("Three sixes - turn over", Palette.TEXT_MUTED)
				await _wait(0.9)
	board.sync(snl_match.state)


func _refresh_ui() -> void:
	var state := snl_match.state
	# Saved after every turn so the match can be continued later; cleared once it ends.
	if state.phase == SnlState.Phase.GAME_OVER:
		AppState.clear_saved_match()
	else:
		AppState.save_match(MatchSave.capture(_config, state))
	_refresh_panels(state.current_seat(), state.phase == SnlState.Phase.GAME_OVER)
	_hint_label.text = "Match over" if state.phase == SnlState.Phase.GAME_OVER else ("Bot is thinking..." if _config.is_bot(state.current_seat()) else "Tap the dice to roll")


func _finish_place(seat: int) -> int:
	return snl_match.state.finish_order.find(seat) + 1


func _panel_status(seat: int) -> String:
	var square := snl_match.state.position_of(seat)
	return "Square %d" % square if square > SnlState.OFF_BOARD else "At start"
