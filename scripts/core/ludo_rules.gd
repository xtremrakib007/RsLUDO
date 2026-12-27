class_name LudoRules
extends RefCounted
## The Ludo rules as pure functions over MatchState. No nodes, drawing or timing.
## Every rule option comes from LudoRulesConfig.


## Where a pawn at `from` would go with `roll`, or -2 if it cannot move.
static func target_progress(rules: LudoRulesConfig, from: int, roll: int, arms: int = BoardLayout.SEAT_COUNT) -> int:
	if from == MatchState.IN_BASE:
		return 0 if rules.start_rolls.has(roll) else -2
	var finish := BoardLayout.finish_progress(arms)
	if from >= finish:
		return -2
	var to := from + roll
	if to > finish:
		if rules.exact_roll_to_finish:
			return -2
		to = finish
	return to


static func legal_moves(state: MatchState, rules: LudoRulesConfig, roll: int) -> Array[LudoMove]:
	var moves: Array[LudoMove] = []
	if state.phase == MatchState.Phase.GAME_OVER:
		return moves
	# In Team Up a player whose pawns are all home moves their partner's pawns.
	var seat := state.moving_seat(state.current_seat())
	for pawn in BoardLayout.PAWNS_PER_PLAYER:
		var from := state.pawn_progress(seat, pawn)
		var to := target_progress(rules, from, roll, state.arms())
		if to < 0:
			continue
		if rules.blocks_enabled and _path_blocked(state, seat, from, to):
			continue
		moves.append(LudoMove.new(seat, pawn, from, to))
	return moves


## Records a dice roll for the current player.
static func apply_roll(state: MatchState, rules: LudoRulesConfig, roll: int) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	if state.phase != MatchState.Phase.AWAITING_ROLL:
		push_warning("Roll ignored: not waiting for a roll.")
		return events
	var seat := state.current_seat()
	state.last_roll = roll
	events.append(GameEvent.new(GameEvent.Type.ROLLED, {"seat": seat, "value": roll}))
	if roll == 6:
		state.consecutive_sixes += 1
	else:
		state.consecutive_sixes = 0
	if roll == 6 and rules.max_consecutive_sixes > 0 and state.consecutive_sixes >= rules.max_consecutive_sixes:
		events.append(GameEvent.new(GameEvent.Type.THREE_SIXES, {"seat": seat}))
		_end_turn(state, events)
		return events
	if legal_moves(state, rules, roll).is_empty():
		events.append(GameEvent.new(GameEvent.Type.NO_MOVES, {"seat": seat}))
		_end_turn(state, events)
		return events
	state.phase = MatchState.Phase.AWAITING_MOVE
	return events


## Moves a pawn. Only a move from legal_moves() is accepted.
static func apply_move(state: MatchState, rules: LudoRulesConfig, move: LudoMove) -> Array[GameEvent]:
	var events: Array[GameEvent] = []
	if state.phase != MatchState.Phase.AWAITING_MOVE:
		push_warning("Move ignored: not waiting for a move.")
		return events
	var chosen: LudoMove = null
	for legal in legal_moves(state, rules, state.last_roll):
		if legal.seat == move.seat and legal.pawn == move.pawn:
			chosen = legal
	if chosen == null:
		push_warning("Move ignored: %s is not legal." % move)
		return events

	var seat := chosen.seat
	var pawn := chosen.pawn
	state.set_pawn_progress(seat, pawn, chosen.to)
	events.append(GameEvent.new(GameEvent.Type.PAWN_MOVED, {"seat": seat, "pawn": pawn, "from": chosen.from, "to": chosen.to}))

	var extra_turn := state.last_roll == 6 and rules.extra_turn_on_six
	var track_index := BoardLayout.progress_to_track_index(seat, chosen.to, state.arms())
	if track_index >= 0 and _capture(state, rules, seat, pawn, track_index, events):
		if rules.first_capture_wins:
			# 1 Kill Win: the capture decides the match.
			state.finish_order.append(seat)
			_end_match(state, events)
			return events
		if rules.extra_turn_on_capture:
			extra_turn = true

	if chosen.to == state.finish_progress():
		events.append(GameEvent.new(GameEvent.Type.PAWN_FINISHED, {"seat": seat, "pawn": pawn}))
		if rules.extra_turn_on_finish:
			extra_turn = true
		if state.has_finished(seat):
			state.finish_order.append(seat)
			events.append(GameEvent.new(GameEvent.Type.PLAYER_FINISHED, {"seat": seat, "place": state.finish_order.size()}))
			if _is_game_over(state, rules):
				_end_match(state, events)
				return events
			extra_turn = false

	if extra_turn:
		state.phase = MatchState.Phase.AWAITING_ROLL
		events.append(GameEvent.new(GameEvent.Type.EXTRA_TURN, {"seat": seat}))
	else:
		_end_turn(state, events)
	return events


## Finished players first (in finishing order), then the rest by progress.
## In Team Up the winning team (both partners home) comes first.
static func ranking(state: MatchState) -> Array[int]:
	var result: Array[int] = []
	var winners := winning_team(state)
	if winners != -9:
		for seat in state.finish_order:
			if state.team_of(seat) == winners:
				result.append(seat)
		for seat in state.seats:
			if state.team_of(seat) == winners and not result.has(seat):
				result.append(seat)
	for seat in state.finish_order:
		if not result.has(seat):
			result.append(seat)
	var rest: Array[int] = []
	for seat in state.seats:
		if not result.has(seat):
			rest.append(seat)
	rest.sort_custom(func(a: int, b: int) -> bool: return state.score(a) > state.score(b))
	result.append_array(rest)
	return result


## Team Up: the team whose partners both brought all pawns home, or -9 when none has yet.
static func winning_team(state: MatchState) -> int:
	if not state.team_mode:
		return -9
	for seat in state.finish_order:
		var partner := state.partner_of(seat)
		if partner < 0 or state.finish_order.has(partner):
			return state.team_of(seat)
	return -9


static func _end_match(state: MatchState, events: Array[GameEvent]) -> void:
	state.phase = MatchState.Phase.GAME_OVER
	var order := ranking(state)
	events.append(GameEvent.new(GameEvent.Type.GAME_OVER, {"winner": order[0], "ranking": order}))


static func _is_game_over(state: MatchState, rules: LudoRulesConfig) -> bool:
	if state.team_mode:
		return winning_team(state) != -9
	if rules.first_capture_wins or not rules.play_until_one_left:
		return true
	return state.seats.size() - state.finish_order.size() <= 1


## Sends opponents on this square back to base. Returns true if anyone was captured.
static func _capture(state: MatchState, rules: LudoRulesConfig, seat: int, pawn: int, track_index: int, events: Array[GameEvent]) -> bool:
	var victims := capture_victims(state, rules, seat, track_index, own_pawns_at(state, seat, track_index))
	for occupant in victims:
		state.set_pawn_progress(occupant.x, occupant.y, MatchState.IN_BASE)
		events.append(GameEvent.new(GameEvent.Type.PAWN_CAPTURED, {
			"seat": seat, "pawn": pawn, "victim_seat": occupant.x, "victim_pawn": occupant.y, "track_index": track_index,
		}))
	return not victims.is_empty()


## The opponent pawns that `seat` captures on `track_index` when it has `attackers` of its
## own pawns standing there (the pawn that just landed included).
## A colour is captured only when the attacker has at least as many pawns on the square:
## 1 vs 1 captures, a single pawn landing on a pair cannot (it just shares the square),
## and a second pawn joining it captures the pair (2 vs 2).
static func capture_victims(state: MatchState, rules: LudoRulesConfig, seat: int, track_index: int, attackers: int) -> Array[Vector2i]:
	var victims: Array[Vector2i] = []
	if track_index < 0:
		return victims
	if rules.safe_squares_enabled and BoardLayout.is_safe_index(track_index):
		return victims
	var groups := {}
	for occupant in state.pawns_at_track_index(track_index):
		if occupant.x == seat:
			continue
		if not state.friendly_capture and state.same_team(seat, occupant.x):
			continue
		if not groups.has(occupant.x):
			groups[occupant.x] = []
		groups[occupant.x].append(occupant)
	for rival in state.seats:
		if not groups.has(rival):
			continue
		var group: Array = groups[rival]
		if group.size() > attackers:
			continue
		for occupant in group:
			victims.append(occupant)
	return victims


## How many of this seat's pawns stand on a main-track square.
static func own_pawns_at(state: MatchState, seat: int, track_index: int) -> int:
	var count := 0
	for occupant in state.pawns_at_track_index(track_index):
		if occupant.x == seat:
			count += 1
	return count


## True if an opponent block (2+ pawns of one colour) stands on a square the pawn would step on.
static func _path_blocked(state: MatchState, seat: int, from: int, to: int) -> bool:
	var first := 0 if from == MatchState.IN_BASE else from + 1
	for p in range(first, mini(to, BoardLayout.last_track_progress(state.arms())) + 1):
		var track_index := BoardLayout.progress_to_track_index(seat, p, state.arms())
		var counts := {}
		for occupant in state.pawns_at_track_index(track_index):
			if occupant.x != seat and not state.same_team(seat, occupant.x):
				counts[occupant.x] = int(counts.get(occupant.x, 0)) + 1
		for rival in counts:
			if int(counts[rival]) >= 2:
				return true
	return false


static func _end_turn(state: MatchState, events: Array[GameEvent]) -> void:
	var from_seat := state.current_seat()
	state.consecutive_sixes = 0
	state.phase = MatchState.Phase.AWAITING_ROLL
	var count := state.seats.size()
	for i in count:
		state.turn_index = (state.turn_index + 1) % count
		if state.takes_turns(state.current_seat()):
			break
	events.append(GameEvent.new(GameEvent.Type.TURN_PASSED, {"from": from_seat, "to": state.current_seat()}))
