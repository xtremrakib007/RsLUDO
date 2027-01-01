extends MatchScreen
## Classic Ludo (pass and play). The LocalMatch decides everything; this screen
## shows the board, plays back the rules' events and collects taps.

const AUTO_MOVE_DELAY := 0.3
const TurnTimerRing := preload("res://scripts/ui/turn_timer_ring.gd")
## Server refusals that only mean the timer already played this step; the board resyncs quietly.
const STALE_ACTION_ERRORS := ["NOT_YOUR_TURN", "ROLL_NOT_ALLOWED", "MOVE_NOT_ALLOWED", "ILLEGAL_MOVE", "STALE_ACTION"]
## Online: from here on the timer line says that the answer to your tap is late.
const SLOW_ANSWER_MS := 1500
## The dice is put down again when the answer takes longer than this.
const MAX_TUMBLE_MS := 5000

var board: BoardView
var board_holder: CenterContainer
var local_match: LocalMatch
## How many capture animations have played, and the last style (for tests).
var captures_played: int = 0
var last_capture_style: int = -1
var _rng := RandomNumberGenerator.new()
var _bot_rng := RandomNumberGenerator.new()
var _online := false
## Watching a cup match live: no seat, no dice or pawns to tap, no chat.
var _watching := false
## Online: the dice was tapped while the last move was still animating on your
## turn. The roll is sent as soon as the animation ends, instead of being lost.
var _roll_wanted := false
## Server messages waiting to be animated, in order.
var _online_queue: Array[Dictionary] = []
var _draining := false
var _last_sequence := -1
var _online_ranking: Array[int] = []
var _forfeited: Array[int] = []
## Ticks (ms) when the current turn's server timer runs out; -1 when unknown.
var _turn_deadline_ms := -1
## Full time (ms) for the step the match waits on (roll or move), from the server.
var _turn_step_ms := 0
var _timer_label: Label
## Countdown ring around the dice (online only).
var _timer_ring: Control
var _connection_note := ""
## Online: seats whose player lost their connection -> ticks (ms) when their held seat runs out.
var _away: Dictionary = {}
## Online only: chat, emoji reactions and voice chat with the other players.
var chat: MatchChat


func build() -> void:
	# Known before the header is built, so an online match gets a menu button, not a pause button.
	_online = OnlineService.active_match
	_watching = _online and OnlineService.watching
	_setup_match(ClassicMode.ID)
	local_match = LocalMatch.new(_config)
	if not _online and not AppState.resume_match.is_empty():
		var restored := MatchSave.restore_ludo_state(AppState.resume_match, _config)
		if restored != null:
			local_match.state = restored
	AppState.resume_match = {}
	if _online:
		_apply_room(OnlineService.room_snapshot)
		_update_away(OnlineService.room_snapshot, Time.get_ticks_msec(), false)
		OnlineService.message_received.connect(_on_online_message)
		OnlineService.match_connection_changed.connect(_on_online_connection)
	_rng.randomize()

	content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_build_board()
	content.add_child(_dice_panel())
	if _online:
		_timer_label = UIKit.label("", 17, Palette.ACCENT, HORIZONTAL_ALIGNMENT_LEFT, true)
		_hint_label.get_parent().add_child(_timer_label)
		_timer_ring = TurnTimerRing.new()
		_timer_ring.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		# A little outside the dice, so the ring frames it.
		var reach := 2 if _six_arms() else 10
		_timer_ring.offset_left = -reach
		_timer_ring.offset_top = -reach
		_timer_ring.offset_right = reach
		_timer_ring.offset_bottom = reach
		_dice_button.add_child(_timer_ring)
		if not _watching:
			chat = MatchChat.new()
			chat.anchor_for_seat = func(seat: int) -> Control: return _panels.get(seat)
			_hint_label.get_parent().get_parent().add_child(chat.make_button_row())

	_finish_setup()
	if chat != null:
		# Above the board and dice, below the menu.
		add_child(chat)
		move_child(chat, _pause_layer.get_index())
	resized.connect(_fit_board)
	_fit_board()
	if _online and local_match.state.pawns_in_play < BoardLayout.PAWNS_PER_PLAYER:
		show_toast(quick_mode_intro(local_match.state.pawns_in_play))
	if _config.rules.first_capture_wins:
		show_toast(KILL_INTRO)
	call_deferred("_restore_board_size")
	_sync_board()
	_bot_rng.randomize()
	_after_events()


## The board with the players around it.
func _build_board() -> void:
	board = BoardView.for_count(_config.player_count())
	if _your_side_seat() >= 0:
		# Like other Ludo apps: your colour at the bottom left, so your dice and
		# card are on your side of the screen. The board turns; colours stay.
		_view_turns = board.turns_to_you(_your_side_seat())
	content.add_child(_players_row(true))
	board_holder = CenterContainer.new()
	board_holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	board_holder.size_flags_vertical = Control.SIZE_EXPAND_FILL
	board_holder.clip_contents = false
	board.looks = _config.looks()
	board.setup(_config.seats())
	board.set_theme_look(AppState.board_theme)
	AudioManager.prepare_victory()
	board.set_view_turns(_view_turns)
	board.pawn_tapped.connect(_on_pawn_tapped)
	board_holder.add_child(board)
	content.add_child(board_holder)
	content.add_child(_players_row(false))


## The seat shown on your side of the screen, or -1 to leave the board as it is.
func _your_side_seat() -> int:
	return OnlineService.local_seat if _online else -1


## Puts the pawns where the match has them.
func _sync_board() -> void:
	board.sync(local_match.state)


## The pawns you can tap now.
func _set_selectable(ids: Array[Vector2i]) -> void:
	board.set_selectable(ids)


func _fit_board() -> void:
	if board == null or board_holder == null or size.x <= 0.0 or size.y <= 0.0:
		return
	# The largest board that fits next to the title, player rows and dice panel.
	var space := _board_space(board_holder)
	var units := board.board_units()
	var tall := units.y / units.x
	var side := maxf(220.0, floorf(minf(space.x, space.y / tall)))
	board.custom_minimum_size = Vector2(side, floorf(side * tall))
	_fit_content_to_board(side)
	board_holder.custom_minimum_size = Vector2(0.0, board.custom_minimum_size.y)
	board_holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	board_holder.queue_sort()


## BaseScreen applies visual density after build(); restore the board's full
## calculated size afterwards so the board is not unintentionally shrunk by 10%.
func _restore_board_size() -> void:
	_fit_board()


func _pausable() -> Node:
	return board


func handle_back() -> void:
	# The back button closes the chat first.
	if chat != null and chat.close_panel():
		return
	super.handle_back()


# --- Turn flow ----------------------------------------------------------

func _on_dice_pressed() -> void:
	if _online and local_match.state.current_seat() != OnlineService.local_seat:
		return
	if _online and _busy and local_match.state.phase == MatchState.Phase.AWAITING_ROLL:
		# The countdown already runs while the last move finishes animating.
		_roll_wanted = true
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
		if OnlineService.roll():
			_tumble_until_answer()
		else:
			_action_not_sent()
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
	# Whose turn it is decides, not whose pawn it is: in Team Up a finished
	# player moves their partner's pawns.
	var turn_seat := local_match.state.current_seat()
	if _busy or is_paused() or _is_bot(turn_seat):
		return
	if _online and turn_seat != OnlineService.local_seat:
		return
	for candidate in local_match.legal_moves():
		if candidate.seat == seat and candidate.pawn == pawn:
			_perform_move(candidate)
			return


func _perform_move(chosen: LudoMove) -> void:
	_busy = true
	_set_selectable([] as Array[Vector2i])
	if _online:
		if not OnlineService.move_pawn(chosen.pawn):
			_action_not_sent()
		return
	var events := local_match.move(chosen)
	await _play_events(events)
	_busy = false
	_after_events()


## Online: the dice tumbles from the tap on, so the wait for the server is never a dead
## moment. It shows no result: only the server's roll makes it land (see ROLLED below).
func _tumble_until_answer() -> void:
	if LiveSettings.is_off("instant_dice"):
		return
	_hint_label.text = "Rolling..."
	AudioManager.start_dice_roll()
	_dice.start_rolling()
	_dice_pulse = create_tween().set_loops()
	_dice_pulse.tween_property(_dice, "scale", Vector2(1.2, 1.2), 0.2).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_dice_pulse.tween_property(_dice, "scale", Vector2.ONE, 0.2).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)


## Puts a tumbling dice down without a roll: refused, no connection, or no answer for long.
func _put_dice_down() -> void:
	if not _dice.is_waiting():
		return
	AudioManager.stop_dice_roll()
	_stop_dice_pulse()
	var state := local_match.state
	_dice.stop_rolling(state.last_roll if state.phase == MatchState.Phase.AWAITING_MOVE and state.last_roll > 0 else _dice.value)


## Nothing went out, so nothing is pretended: say so. The board is ready for another tap,
## or carries on by itself when the connection is back.
func _action_not_sent() -> void:
	if OnlineService.action_pending():
		return
	show_toast("No connection. Your tap was not sent.")
	_busy = false
	if local_match.state.phase == MatchState.Phase.AWAITING_ROLL:
		_start_dice_pulse()
	elif not _all_same_move(local_match.legal_moves()):
		var ids: Array[Vector2i] = []
		for candidate in local_match.legal_moves():
			ids.append(Vector2i(candidate.seat, candidate.pawn))
		_set_selectable(ids)


## Decides what the player does next once all animations have finished.
func _after_events() -> void:
	_refresh_ui()
	_autosave()
	var state := local_match.state
	if state.phase == MatchState.Phase.GAME_OVER:
		_finish_match(_online_ranking if _online and not _online_ranking.is_empty() else local_match.ranking())
		return
	if state.phase != MatchState.Phase.AWAITING_ROLL or (_online and state.current_seat() != OnlineService.local_seat):
		_roll_wanted = false
	if state.phase == MatchState.Phase.AWAITING_ROLL:
		if _online and state.current_seat() != OnlineService.local_seat:
			_hint_label.text = _waiting_text("roll", state.current_seat())
			return
		if _roll_wanted:
			_roll_wanted = false
			_roll_turn()
			return
		if _is_bot(state.current_seat()):
			_bot_roll()
		else:
			_start_dice_pulse()
		return
	if _online and state.current_seat() != OnlineService.local_seat:
		_hint_label.text = _waiting_text("move", state.current_seat())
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
	_set_selectable(ids)


## Keeps the offline match saved after every turn, so it can be continued later
## (and on other devices when signed in). A finished match is no longer saved.
func _autosave() -> void:
	if _online:
		return
	if local_match.state.phase == MatchState.Phase.GAME_OVER:
		AppState.clear_saved_match()
	else:
		AppState.save_match(MatchSave.capture(_config, local_match.state))


## True when every legal move ends the same way (e.g. several pawns in base and a six).
func _is_bot(seat: int) -> bool:
	return false if _online else _config.is_bot(seat)


func _bot_roll() -> void:
	_busy = true
	_refresh_ui()
	await _wait(_bot_pause(_bot_rng.randf_range(0.55, 1.0)))
	_busy = false
	_roll_turn()


func _bot_move(moves: Array[LudoMove]) -> void:
	if moves.is_empty():
		return
	_busy = true
	var choice := LudoBot.choose_move(local_match.state, local_match.rules, moves, _bot_rng)
	_refresh_ui()
	# Like a person: quick when there is nothing to choose, longer when there is.
	await _wait(_bot_pause(_bot_rng.randf_range(0.4, 0.7) if _all_same_move(moves) else _bot_rng.randf_range(0.75, 1.5)))
	if not _all_same_move(moves):
		_set_selectable([Vector2i(choice.seat, choice.pawn)] as Array[Vector2i])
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
				if d["seat"] == _config.owner_seat:
					AppState.count_in_match("captures")
				await _play_capture(d["seat"], d["pawn"], d["victim_seat"], d["victim_pawn"])
				if _config.rules.first_capture_wins:
					AudioManager.play_win()
					_show_banner("First capture wins!", Palette.seat_color(d["seat"]))
					Fx.confetti(self, 2.2, 50)
					await _wait(1.0)
			GameEvent.Type.PAWN_FINISHED:
				if d["seat"] == _config.owner_seat:
					AppState.count_in_match("pawns_home")
				AudioManager.play_pawn_home()
				_pawn_home_sparkle(d["seat"], d["pawn"])
				_show_banner("Pawn home!", Palette.seat_color(d["seat"]))
				await _wait(0.4)
			GameEvent.Type.PLAYER_FINISHED:
				AudioManager.play_win()
				_show_banner(finished_banner_text(d), Palette.seat_color(d["seat"]))
				Fx.confetti(self, 2.2, 50)
				for pawn in local_match.state.pawns_in_play:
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
	_sync_board()


## Gold stars and a ring of the pawn's colour where it reaches home.
func _pawn_home_sparkle(seat: int, pawn: int) -> void:
	var node := board.pawn_node(seat, pawn)
	if node == null:
		return
	var cs := board.cell_size()
	var at := node.position + Vector2(0, -cs * 0.4)
	Fx.ring(board, at, Palette.seat_color(seat).lightened(0.3), cs * 1.6, 0.55, maxf(2.0, cs * 0.12))
	Fx.burst(board, at, Palette.GOLD_TOP, 16, cs * 1.1, true)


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


## The note shown when a 1 Kill Win match opens.
const KILL_INTRO := "1 Kill Win: the first capture wins! Stars are safe."


## The note shown when an online Quick mode match opens.
static func quick_mode_intro(pawns: int) -> String:
	return "Quick: %d pawns each. First to bring them home wins!" % pawns


func _is_online() -> bool:
	return _online


func _subtitle() -> String:
	if OnlineService.active_match:
		var room := OnlineService.room_snapshot
		if OnlineService.watching:
			return "Watching live • %s" % str(room.get("tournament_name", "Cup match"))
		if room.get("tournament_name") != null:
			return "Online tournament • %s" % str(room.tournament_name)
		if int(room.get("entry", 0)) > 0 and room.get("prizes") is Dictionary:
			return "Entry %d • Winner gets %d coins" % [int(room.entry), int(room.prizes.first)]
		return "Online match • server dice"
	return super._subtitle()


## Applies a server room snapshot: board state, timer and forfeited seats.
## `received_ms` is when the message arrived, so time spent animating earlier
## messages is not added to the countdown.
func _apply_room(room: Dictionary, received_ms: int = -1) -> void:
	_apply_online_snapshot(room.get("state", {}))
	if received_ms < 0:
		received_ms = Time.get_ticks_msec()
	if room.get("turn_ms_left") != null:
		_turn_deadline_ms = received_ms + int(room.turn_ms_left)
	else:
		_turn_deadline_ms = -1
	_turn_step_ms = int(room.get("turn_timeout_ms", 0)) if room.get("turn_timeout_ms") != null else 0
	var state: Dictionary = room.get("state", {}) if room.get("state") is Dictionary else {}
	_forfeited.clear()
	for seat in state.get("forfeited", []):
		_forfeited.append(int(seat))
	_last_sequence = maxi(_last_sequence, int(state.get("sequence", -1)))


func _apply_online_snapshot(snapshot: Dictionary) -> void:
	if snapshot.is_empty(): return
	var seats: Array[int] = []
	for value in snapshot.get("seats",[]): seats.append(int(value))
	var teams := {}
	var team_data: Variant = snapshot.get("teams", {})
	if bool(snapshot.get("team", false)) and team_data is Dictionary:
		for key in team_data:
			teams[int(key)] = int(team_data[key])
	var state := MatchState.create(seats, not teams.is_empty(), teams, false)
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
	state.pawns_in_play = clampi(int(snapshot.get("pawns_in_play", BoardLayout.PAWNS_PER_PLAYER)), 1, BoardLayout.PAWNS_PER_PLAYER)
	local_match.state = state


func _on_online_connection(connected: bool, detail: String) -> void:
	_connection_note = "" if connected else detail
	# The server sends players their match by itself; people watching ask for it.
	if connected and _watching:
		OnlineService.request_resync()


func _on_online_message(message: Dictionary) -> void:
	if not _online: return
	var kind := str(message.get("type", ""))
	if kind == "WELCOME" and not _watching:
		if bool(message.get("restarted", false)):
			show_toast("The server was restarted. Your match goes on.")
		elif message.has("in_room") and not bool(message.in_room):
			_match_is_gone(str(message.get("auth_error", "")) == "SESSION_EXPIRED")
		return
	if message.get("room") is Dictionary:
		_update_away(message.room, Time.get_ticks_msec(), true)
		if kind == "ROOM_SNAPSHOT" and not _draining:
			_refresh_deadline(message.room)
	if kind == "ERROR":
		if chat != null and chat.handles_error(message):
			return
		if str(message.get("reason", "")) in STALE_ACTION_ERRORS:
			# The timer played this step a moment before the tap arrived: just catch up.
			OnlineService.request_resync()
			return
		if not _draining and not OnlineService.action_pending():
			_put_dice_down()
			show_toast(OnlineService.error_text(message))
			_busy = false
			_after_events()
		return
	if kind in ["MATCH_EVENT", "RESYNC"]:
		message["_received_ms"] = Time.get_ticks_msec()
		_online_queue.append(message)
		if not _draining:
			_drain_online_queue()
	elif kind == "SESSION_REPLACED":
		show_toast("You signed in on another device.")
	elif kind == "ROOM_CLOSED":
		_match_is_gone(false)


## Back online, but this match no longer has a seat for you. Without this the board would
## stay there, dead.
func _match_is_gone(signed_out: bool) -> void:
	if local_match.state.phase == MatchState.Phase.GAME_OVER or has_node("MatchGone"):
		return
	_busy = true
	_put_dice_down()
	var popup := PopupCard.new()
	popup.name = "MatchGone"
	popup.box.add_child(UIKit.title("You were signed out" if signed_out else "Your match is over", 30, Palette.GOLD_TOP, HORIZONTAL_ALIGNMENT_CENTER))
	popup.box.add_child(UIKit.label("Sign in again to go back to your match. Your seat is kept for a short time." if signed_out else "You were away too long, or the match ended without you.", 20, Palette.TEXT, HORIZONTAL_ALIGNMENT_CENTER, true))
	popup.add_button("SIGN IN" if signed_out else "OK", UIKit.ButtonKind.PRIMARY, popup.close).name = "MatchGoneOk"
	popup.closed.connect(SceneRouter.goto.bind("account" if signed_out else "online"))
	add_child(popup)


## Plays queued server messages one at a time so animations never overlap.
func _drain_online_queue() -> void:
	_draining = true
	_busy = true
	_set_selectable([] as Array[Vector2i])
	_stop_dice_pulse()
	while not _online_queue.is_empty() and is_inside_tree():
		var message: Dictionary = _online_queue.pop_front()
		var room: Dictionary = message.get("room", {})
		var received := int(message.get("_received_ms", -1))
		if str(message.get("type", "")) == "RESYNC":
			_apply_room(room, received)
			# Also when it is behind: after a restart the server goes on from its last save.
			_last_sequence = OnlineService.sequence_of(room)
			_sync_board()
			if not OnlineService.action_pending():
				_put_dice_down()
			continue
		var sequence := int(message.get("sequence", -1))
		if sequence <= _last_sequence:
			continue
		# The board animates from the event data, then syncs to the new snapshot.
		_apply_room(room, received)
		_last_sequence = maxi(_last_sequence, sequence)
		if message.get("auto", false):
			_show_timeout_banner(int(message.get("auto_seat", -1)), str(message.get("auto_step", "")))
		await _play_online_events(message.get("events", []))
	_draining = false
	if OnlineService.action_pending():
		# Someone left while your roll or move is on its way: go on waiting for it.
		return
	_busy = false
	if is_inside_tree():
		_put_dice_down()
		_after_events()


func _play_online_events(items: Array) -> void:
	var event_types := {
		"ROLLED": GameEvent.Type.ROLLED,
		"NO_MOVES": GameEvent.Type.NO_MOVES,
		"THREE_SIXES": GameEvent.Type.THREE_SIXES,
		"PAWN_MOVED": GameEvent.Type.PAWN_MOVED,
		"PAWN_CAPTURED": GameEvent.Type.PAWN_CAPTURED,
		"PAWN_FINISHED": GameEvent.Type.PAWN_FINISHED,
		"LADDER_CLIMB": GameEvent.Type.LADDER_CLIMB,
		"SNAKE_SLIDE": GameEvent.Type.SNAKE_SLIDE,
		"PLAYER_FINISHED": GameEvent.Type.PLAYER_FINISHED,
		"GAME_OVER": GameEvent.Type.GAME_OVER,
	}
	var mapped: Array[GameEvent] = []
	var forfeits: Array[int] = []
	for item in items:
		if not item is Dictionary:
			continue
		var event_name := str(item.get("type", ""))
		if event_name == "PLAYER_FORFEITED":
			forfeits.append(int(item.get("seat", -1)))
		elif event_name == "GAME_OVER":
			_online_ranking.clear()
			for seat in item.get("ranking", []):
				_online_ranking.append(int(seat))
		elif event_name == "ROLLED":
			var value := int(item.get("value", 1))
			AudioManager.start_dice_roll()
			await _animate_dice(value)
			AudioManager.stop_dice_roll()
			AudioManager.play_dice_land(value)
		elif event_types.has(event_name):
			var data: Dictionary = item.duplicate()
			data.erase("type")
			mapped.append(GameEvent.new(event_types[event_name], data))
	await _play_events(mapped)
	for seat in forfeits:
		_show_banner("%s left the match" % _name(seat), Palette.TEXT_MUTED)
		await _wait(0.9)


## Tracks who lost their connection, from the players in a server room, and says
## when someone drops or comes back.
func _update_away(room: Dictionary, received_ms: int, announce: bool) -> void:
	var players: Array = room.get("players", []) if room.get("players") is Array else []
	if str(room.get("status", "")) != "PLAYING":
		_away.clear()
		return
	for data in players:
		if not data is Dictionary:
			continue
		var seat := int(data.get("seat", -1))
		if seat < 0 or seat == OnlineService.local_seat:
			continue
		var away := not bool(data.get("connected", true)) and not bool(data.get("forfeited", false)) and data.get("away_ms_left") != null
		if away:
			if announce and not _away.has(seat):
				show_toast("%s lost connection. Their seat is kept for %ds." % [_name(seat), int(ceil(int(data.away_ms_left) / 1000.0))])
			_away[seat] = received_ms + int(data.away_ms_left)
		elif _away.has(seat):
			_away.erase(seat)
			if _status_labels.has(seat):
				(_status_labels[seat] as Label).text = _status_text(seat)
			if announce and not bool(data.get("forfeited", false)):
				show_toast("%s is back." % _name(seat))


## A room update for the step already on the board: keep the countdown in step with the
## server (it shortens the turn of a player who just lost their connection).
func _refresh_deadline(room: Dictionary) -> void:
	var state: Dictionary = room.get("state", {}) if room.get("state") is Dictionary else {}
	if int(state.get("sequence", -1)) != _last_sequence or room.get("turn_ms_left") == null:
		return
	_turn_deadline_ms = Time.get_ticks_msec() + int(room.turn_ms_left)


## Seconds a player who lost their connection still has to come back (0 when none).
func away_seconds_left(seat: int) -> int:
	if not _away.has(seat):
		return 0
	return int(ceil(maxi(0, int(_away[seat]) - Time.get_ticks_msec()) / 1000.0))


func _status_text(seat: int) -> String:
	var place := _finish_place(seat)
	return ("%s place" % place_name(place)) if place > 0 else _panel_status(seat)


## Your own line while the connection is down mid-match.
static func offline_text(ms_left: int) -> String:
	if ms_left <= 0:
		return "Connection lost. Still trying to reconnect..."
	return "Connection lost. Reconnecting... your seat is kept for %ds" % int(ceil(ms_left / 1000.0))


## Says who ran out of time when the server rolled or moved for them.
func _show_timeout_banner(seat: int, step: String) -> void:
	if seat < 0:
		return
	var mine := seat == OnlineService.local_seat
	var text := ""
	if step == "move":
		text = "Time's up - a pawn moved for you" if mine else "%s ran out of time - a pawn moved" % _name(seat)
	else:
		text = "Time's up - the dice rolled for you" if mine else "%s ran out of time - the dice rolled" % _name(seat)
	_show_banner(text, Palette.TEXT_MUTED)


## Milliseconds the countdown shows: the time left for this step, never more than
## the step's full time (the server adds a little while the apps animate).
func turn_ms_shown() -> int:
	if _turn_deadline_ms < 0 or local_match.state.phase == MatchState.Phase.GAME_OVER:
		return -1
	var left := maxi(0, _turn_deadline_ms - Time.get_ticks_msec())
	return mini(left, _turn_step_ms) if _turn_step_ms > 0 else left


## The countdown line under the hint, e.g. "Roll within 7s or the dice rolls for you".
static func countdown_text(mine: bool, waiting_for_move: bool, seconds: int, player_name: String) -> String:
	if mine:
		if waiting_for_move:
			return "Pick a pawn within %ds or one moves for you" % seconds
		return "Roll within %ds or the dice rolls for you" % seconds
	return "%s has %ds to %s" % [player_name, seconds, "move" if waiting_for_move else "roll"]


func _process(delta: float) -> void:
	super._process(delta)
	if _timer_label == null:
		return
	if _dice.is_waiting() and (OnlineService.action_waited_ms() > MAX_TUMBLE_MS or not _connection_note.is_empty()):
		_put_dice_down()
	var shown := turn_ms_shown()
	if _timer_ring != null:
		# Hidden while the dice or pawns are still animating the last action.
		_timer_ring.call("set_time", shown if not _draining else 0, _turn_step_ms if shown >= 0 and not _draining else 0)
	var line := ""
	var kept := OnlineService.seat_kept_ms_left()
	if kept >= 0:
		line = offline_text(kept)
	elif not _connection_note.is_empty():
		line = _connection_note
	elif OnlineService.action_waited_ms() > SLOW_ANSWER_MS:
		line = "Slow connection. Waiting for the server..."
	elif shown >= 0:
		var seconds := int(ceil(shown / 1000.0))
		var seat := local_match.state.current_seat()
		if _away.has(seat):
			line = "%s lost connection - their turn plays by itself" % _name(seat)
		else:
			line = countdown_text(seat == OnlineService.local_seat, local_match.state.phase == MatchState.Phase.AWAITING_MOVE, seconds, _name(seat))
	for seat in _away:
		if _status_labels.has(seat):
			(_status_labels[seat] as Label).text = _status_text(seat)
	var viewers := viewers_text(int(OnlineService.room_snapshot.get("viewers", 0)) if OnlineService.room_snapshot.get("viewers") != null else 0)
	if not viewers.is_empty():
		line = viewers if line.is_empty() else "%s  •  %s" % [line, viewers]
	_timer_label.text = line
	if _menu_timer_label != null:
		_menu_timer_label.text = line


func _refresh_ui() -> void:
	var state := local_match.state
	_refresh_panels(state.current_seat(), state.phase == MatchState.Phase.GAME_OVER)
	match state.phase:
		MatchState.Phase.AWAITING_ROLL:
			_hint_label.text = "Bot is thinking..." if _is_bot(state.current_seat()) else "Tap the dice to roll"
		MatchState.Phase.AWAITING_MOVE:
			if _is_bot(state.current_seat()):
				_hint_label.text = "Bot is choosing a pawn..."
			elif state.moving_seat(state.current_seat()) != state.current_seat():
				_hint_label.text = helping_text(_name(state.moving_seat(state.current_seat())), state.last_roll)
			else:
				_hint_label.text = "Tap a glowing pawn to move it %d" % state.last_roll
		_:
			_hint_label.text = "Match over"


## Online hint while another player has the turn. Once you have finished, the
## match keeps going for the next places and you can watch or leave.
func _waiting_text(action: String, seat: int) -> String:
	if _watching:
		return watching_text(_name(seat), action)
	var place := _finish_place(OnlineService.local_seat)
	if place > 0:
		return "You finished %s! %s is playing for the next place." % [place_name(place), _name(seat)]
	return "Waiting for %s to %s..." % [_name(seat), action]


## The hint while watching a cup match live.
static func watching_text(player_name: String, action: String) -> String:
	return "Watching live: %s's turn to %s" % [player_name, action]


## The note on how many people watch this match, or "".
static func viewers_text(count: int) -> String:
	if count <= 0:
		return ""
	return "1 person watching" if count == 1 else "%d people watching" % count


## A watcher sees who won, then goes back to the cups.
func _finish_match(ranking: Array[int]) -> void:
	if _watching:
		if not ranking.is_empty():
			_show_banner("%s wins!" % _name(ranking[0]), Palette.ACCENT)
		await _wait(2.5)
		OnlineService.stop_watching()
		SceneRouter.goto("tournaments")
		return
	await super._finish_match(ranking)


## Banner when a player brings their last pawn home.
func finished_banner_text(d: Dictionary) -> String:
	var seat := int(d["seat"])
	if _config.team_mode:
		var partner := local_match.state.partner_of(seat)
		if partner >= 0 and not local_match.state.finish_order.has(partner):
			return "%s brought all pawns home! Now they help %s." % [_name(seat), _name(partner)]
		return "%s brought all pawns home!" % _name(seat)
	return "%s brought all pawns home - %s place!" % [_name(seat), place_name(int(d.get("place", 1)))]


## Team Up hint for a finished player moving their partner's pawns.
static func helping_text(partner_name: String, roll: int) -> String:
	return "Help your partner: tap one of %s's glowing pawns to move it %d" % [partner_name, roll]


## Team Up has no places: the team wins together and a finished partner keeps helping.
func _finish_place(seat: int) -> int:
	if _config.team_mode:
		return 0
	return local_match.state.finish_order.find(seat) + 1


func _local_finish_place() -> int:
	return _finish_place(OnlineService.local_seat) if _online else 0


func _panel_status(seat: int) -> String:
	if _online and seat in _forfeited:
		return "Left the match"
	if _online and _away.has(seat):
		return "Reconnecting... %ds" % away_seconds_left(seat)
	var home := "Home %d/%d" % [local_match.state.pawns_finished(seat), local_match.state.pawns_in_play]
	if _config.team_mode:
		var team := "A" if _config.team_for_seat(seat) == 0 else "B"
		if local_match.state.finish_order.has(seat) and local_match.state.moving_seat(seat) != seat:
			return "TEAM %s • All home, helping" % team
		return "TEAM %s • %s" % [team, home]
	return home
