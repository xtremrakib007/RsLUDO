extends MatchScreen
## Classic Ludo (pass and play). The LocalMatch decides everything; this screen
## shows the board, plays back the rules' events and collects taps.

const AUTO_MOVE_DELAY := 0.3
## Space used by everything except the board (header, player rows, dice panel, gaps, margins).
const NON_BOARD_HEIGHT := 720.0

var board: BoardView
var board_holder: CenterContainer
var local_match: LocalMatch
## How many capture animations have played, and the last style (for tests).
var captures_played: int = 0
var last_capture_style: int = -1
var _rng := RandomNumberGenerator.new()
var _bot_rng := RandomNumberGenerator.new()
var _online := false


func build() -> void:
	_setup_match(ClassicMode.ID)
	local_match = LocalMatch.new(_config)
	_online = OnlineService.active_match
	if _online:
		_apply_online_snapshot(OnlineService.room_snapshot.get("state",{}))
		OnlineService.message_received.connect(_on_online_message)
	_rng.randomize()

	content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	content.add_child(_corner_row(0, 1))
	board_holder = CenterContainer.new()
	board_holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	board_holder.size_flags_vertical = Control.SIZE_EXPAND_FILL
	board_holder.clip_contents = false
	board = BoardView.new()
	board.setup(_config.seats())
	board.pawn_tapped.connect(_on_pawn_tapped)
	board_holder.add_child(board)
	content.add_child(board_holder)
	content.add_child(_corner_row(3, 2))
	content.add_child(_dice_panel())

	_finish_setup()
	resized.connect(_fit_board)
	_fit_board()
	call_deferred("_restore_board_size")
	board.sync(local_match.state)
	_bot_rng.randomize()
	_after_events()


func _fit_board() -> void:
	if board == null or board_holder == null or size.x <= 0.0 or size.y <= 0.0:
		return
	# Reserve room for the title, player rows, dice panel and safe-area margins.
	# The remaining square is the largest board that can fit without clipping.
	var available_width := minf(size.x - 40.0, MAX_CONTENT_WIDTH - 24.0)
	var available_height := size.y - NON_BOARD_HEIGHT
	var side := clampf(minf(available_width, available_height), 220.0, 700.0)
	board.custom_minimum_size = Vector2(side, side)
	board_holder.custom_minimum_size = Vector2(0.0, side)
	board_holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	board_holder.queue_sort()
	board.queue_redraw()


## BaseScreen applies visual density after build(); restore the board's full
## calculated size afterwards so the board is not unintentionally shrunk by 10%.
func _restore_board_size() -> void:
	_fit_board()


func _pausable() -> Node:
	return board


# --- Turn flow ----------------------------------------------------------

func _on_dice_pressed() -> void:
	if _online and local_match.state.current_seat() != OnlineService.local_seat:
		return
	if _is_bot(local_match.state.current_seat()):
		return
	_roll_turn()


func _roll_turn() -> void:
	if _busy or is_paused() or local_match.state.phase != MatchState.Phase.AWAITING_ROLL:
		return
	_busy = true
	_stop_dice_pulse()
	if _online:
		OnlineService.roll()
		return
	AudioManager.start_dice_roll()
	var events := local_match.roll()
	await _animate_dice(local_match.state.last_roll)
	AudioManager.stop_dice_roll()
	AudioManager.play_dice_land(local_match.state.last_roll)
	await _play_events(events)
	_busy = false
	_after_events()


func _on_pawn_tapped(seat: int, pawn: int) -> void:
	if _busy or is_paused() or _is_bot(seat):
		return
	if _online and seat != OnlineService.local_seat:
		return
	for candidate in local_match.legal_moves():
		if candidate.seat == seat and candidate.pawn == pawn:
			_perform_move(candidate)
			return


func _perform_move(chosen: LudoMove) -> void:
	_busy = true
	board.set_selectable([] as Array[Vector2i])
	if _online:
		OnlineService.move_pawn(chosen.pawn)
		return
	var events := local_match.move(chosen)
	await _play_events(events)
	_busy = false
	_after_events()


## Decides what the player does next once all animations have finished.
func _after_events() -> void:
	_refresh_ui()
	var state := local_match.state
	if state.phase == MatchState.Phase.GAME_OVER:
		_finish_match(local_match.ranking())
		return
	if state.phase == MatchState.Phase.AWAITING_ROLL:
		if _online and state.current_seat() != OnlineService.local_seat:
			_hint_label.text = "Waiting for %s to roll..." % _name(state.current_seat())
			return
		if _is_bot(state.current_seat()):
			_bot_roll()
		else:
			_start_dice_pulse()
		return
	if _online and state.current_seat() != OnlineService.local_seat:
		_hint_label.text = "Waiting for %s to move..." % _name(state.current_seat())
		return
	var moves := local_match.legal_moves()
	if _is_bot(state.current_seat()):
		_bot_move(moves)
		return
	if _all_same_move(moves):
		# Only one real choice: move it automatically.
		_busy = true
		await _wait(AUTO_MOVE_DELAY)
		_perform_move(moves[0])
		return
	var ids: Array[Vector2i] = []
	for candidate in moves:
		ids.append(Vector2i(candidate.seat, candidate.pawn))
	board.set_selectable(ids)


## True when every legal move ends the same way (e.g. several pawns in base and a six).
func _is_bot(seat: int) -> bool:
	return false if _online else _config.is_bot(seat)


func _bot_roll() -> void:
	_busy = true
	_refresh_ui()
	await _wait(_bot_rng.randf_range(0.55, 1.0))
	_busy = false
	_roll_turn()


func _bot_move(moves: Array[LudoMove]) -> void:
	if moves.is_empty():
		return
	_busy = true
	var choice := LudoBot.choose_move(local_match.state, local_match.rules, moves, _bot_rng)
	_refresh_ui()
	await _wait(_bot_rng.randf_range(0.65, 1.15))
	if not _all_same_move(moves):
		board.set_selectable([Vector2i(choice.seat, choice.pawn)] as Array[Vector2i])
		await _wait(0.25)
	_perform_move(choice)


func _all_same_move(moves: Array[LudoMove]) -> bool:
	for candidate in moves:
		if candidate.from != moves[0].from or candidate.to != moves[0].to:
			return false
	return not moves.is_empty()


func _play_events(events: Array[GameEvent]) -> void:
	for event in events:
		var d := event.data
		match event.type:
			GameEvent.Type.PAWN_MOVED:
				await board.animate_move(d["seat"], d["pawn"], d["from"], d["to"])
			GameEvent.Type.PAWN_CAPTURED:
				await _play_capture(d["seat"], d["pawn"], d["victim_seat"], d["victim_pawn"])
			GameEvent.Type.PAWN_FINISHED:
				AudioManager.play_pawn_home()
				_show_banner("Pawn home!", Palette.seat_color(d["seat"]))
				await _wait(0.4)
			GameEvent.Type.PLAYER_FINISHED:
				AudioManager.play_win()
				_show_banner("%s brought all pawns home!" % _name(d["seat"]), Palette.seat_color(d["seat"]))
				for pawn in BoardLayout.PAWNS_PER_PLAYER:
					CaptureAnimator.celebrate(board, board.pawn_node(d["seat"], pawn), board.cell_size())
				await _wait(1.0)
			GameEvent.Type.EXTRA_TURN:
				_show_banner("Roll again!", Palette.ACCENT)
				await _wait(0.35)
			GameEvent.Type.NO_MOVES:
				_show_banner("No moves", Palette.TEXT_MUTED)
				await _wait(0.7)
			GameEvent.Type.THREE_SIXES:
				_show_banner("Three sixes - turn over", Palette.TEXT_MUTED)
				await _wait(0.9)
	board.sync(local_match.state)


## Random cartoon attack, opponent back to base, attacker celebrates.
## Runs only for a PAWN_CAPTURED event from the rules.
func _play_capture(seat: int, pawn: int, victim_seat: int, victim_pawn: int) -> void:
	var attacker := board.pawn_node(seat, pawn)
	var victim := board.pawn_node(victim_seat, victim_pawn)
	if attacker == null or victim == null:
		return
	last_capture_style = CaptureAnimator.pick_style(_rng, last_capture_style)
	captures_played += 1
	await CaptureAnimator.play(board, attacker, victim, last_capture_style, board.cell_size(), board.base_position(victim_seat, victim_pawn))
	await CaptureAnimator.celebrate(board, attacker, board.cell_size())


func _apply_online_snapshot(snapshot: Dictionary) -> void:
	if snapshot.is_empty(): return
	var seats: Array[int] = []
	for value in snapshot.get("seats",[]): seats.append(int(value))
	var state := MatchState.create(seats)
	var progress: Dictionary = snapshot.get("progress",{})
	for seat in seats:
		var values: Array = progress.get(str(seat),progress.get(seat,[-1,-1,-1,-1]))
		var pawns: Array[int] = []
		for value in values: pawns.append(int(value))
		state.progress[seat] = pawns
	state.turn_index = int(snapshot.get("turn_index",0))
	state.phase = int(snapshot.get("phase",0))
	state.last_roll = int(snapshot.get("last_roll",0))
	state.consecutive_sixes = int(snapshot.get("consecutive_sixes",0))
	for seat in snapshot.get("finish_order",[]): state.finish_order.append(int(seat))
	local_match.state = state


func _on_online_message(message: Dictionary) -> void:
	if not _online: return
	if str(message.get("type","")) == "ERROR":
		_busy = false
		_refresh_ui()
		_after_events()
		return
	if str(message.get("type","")) != "MATCH_EVENT": return
	var room: Dictionary = message.get("room",{})
	_apply_online_snapshot(room.get("state",{}))
	var mapped: Array[GameEvent] = []
	var event_types := {
		"ROLLED": GameEvent.Type.ROLLED,
		"NO_MOVES": GameEvent.Type.NO_MOVES,
		"THREE_SIXES": GameEvent.Type.THREE_SIXES,
		"PAWN_MOVED": GameEvent.Type.PAWN_MOVED,
		"PAWN_CAPTURED": GameEvent.Type.PAWN_CAPTURED,
		"PAWN_FINISHED": GameEvent.Type.PAWN_FINISHED,
		"PLAYER_FINISHED": GameEvent.Type.PLAYER_FINISHED,
		"GAME_OVER": GameEvent.Type.GAME_OVER,
	}
	for item in message.get("events",[]):
		var event_name := str(item.get("type",""))
		if event_types.has(event_name):
			var data: Dictionary = item.duplicate()
			data.erase("type")
			mapped.append(GameEvent.new(event_types[event_name],data))
	_busy = true
	for event in mapped:
		if event.type == GameEvent.Type.ROLLED:
			AudioManager.start_dice_roll()
			await _animate_dice(int(event.data.get("value",1)))
			AudioManager.stop_dice_roll()
			AudioManager.play_dice_land(int(event.data.get("value",1)))
	await _play_events(mapped)
	_busy = false
	_after_events()


func _refresh_ui() -> void:
	var state := local_match.state
	_refresh_panels(state.current_seat(), state.phase == MatchState.Phase.GAME_OVER)
	match state.phase:
		MatchState.Phase.AWAITING_ROLL:
			_hint_label.text = "Bot is thinking..." if _is_bot(state.current_seat()) else "Tap the dice to roll"
		MatchState.Phase.AWAITING_MOVE:
			_hint_label.text = "Bot is choosing a pawn..." if _is_bot(state.current_seat()) else "Tap a glowing pawn to move it %d" % state.last_roll
		_:
			_hint_label.text = "Match over"


func _panel_status(seat: int) -> String:
	var home := "Home %d/4" % local_match.state.pawns_finished(seat)
	if _config.team_mode:
		return "TEAM %s • %s" % ["A" if _config.team_for_seat(seat) == 0 else "B", home]
	return home
