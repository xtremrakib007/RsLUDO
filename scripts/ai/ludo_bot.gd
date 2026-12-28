class_name LudoBot
extends RefCounted
## Deterministic rule-aware scoring for an offline Classic Ludo opponent.

const CAPTURE_SCORE := 125.0
const FINISH_SCORE := 105.0
const HOME_COLUMN_SCORE := 58.0
const START_SCORE := 42.0
const SAFE_SCORE := 24.0
## Landing next to an own pawn makes a pair that one opponent pawn cannot capture.
const PAIR_SCORE := 18.0
const DANGER_PENALTY := 92.0
const PROGRESS_WEIGHT := 0.42
## 1 Kill Win: a capture wins outright and being captured loses, so danger counts for more.
const KILL_WIN_SCORE := 10000.0
const KILL_DANGER_FACTOR := 2.5


static func choose_move(state: MatchState, rules: LudoRulesConfig, moves: Array[LudoMove], rng: RandomNumberGenerator = null) -> LudoMove:
	if moves.is_empty():
		return null
	var chosen: LudoMove = moves[0]
	var best_score := -INF
	for move in moves:
		var score := score_move(state, rules, move)
		if rng != null:
			score += rng.randf() * 0.75
		if score > best_score:
			best_score = score
			chosen = move
	return chosen


static func score_move(state: MatchState, rules: LudoRulesConfig, move: LudoMove) -> float:
	var score := 0.0
	var fear := KILL_DANGER_FACTOR if rules.first_capture_wins else 1.0
	var arms := state.arms()
	var last_track := BoardLayout.last_track_progress(arms)
	var from_index := BoardLayout.progress_to_track_index(move.seat, move.from, arms)
	var to_index := BoardLayout.progress_to_track_index(move.seat, move.to, arms)
	if move.from == MatchState.IN_BASE:
		score += START_SCORE
		if _pawns_out(state, move.seat) == 0:
			score += 24.0
	if move.to == state.finish_progress():
		score += FINISH_SCORE
	elif move.to > last_track and move.from <= last_track:
		score += HOME_COLUMN_SCORE
	# Own pawns on the target square once this pawn lands there.
	var own_after := 0
	if to_index >= 0:
		own_after = LudoRules.own_pawns_at(state, move.seat, to_index) + 1
		for occupant in LudoRules.capture_victims(state, rules, move.seat, to_index, own_after):
			score += CAPTURE_SCORE + float(state.pawn_progress(occupant.x, occupant.y)) * 1.1 + (KILL_WIN_SCORE if rules.first_capture_wins else 0.0)
	if from_index >= 0:
		var own_before := LudoRules.own_pawns_at(state, move.seat, from_index)
		if own_before == 2:
			# Leaving a pair leaves the other pawn open to a single attacker.
			score -= fear * DANGER_PENALTY * 0.5 * danger(state, rules, move.seat, from_index)
		elif own_before < 2:
			score += fear * 65.0 * danger(state, rules, move.seat, from_index) * (0.5 + float(move.from) / 100.0)
	if to_index >= 0:
		if rules.safe_squares_enabled and BoardLayout.is_safe_index(to_index):
			score += SAFE_SCORE
		elif own_after >= 2:
			# A pair cannot be captured by one pawn, so it is nearly safe.
			score += PAIR_SCORE
		else:
			score -= fear * DANGER_PENALTY * danger(state, rules, move.seat, to_index) * (0.6 + float(move.to) / 80.0)
	score += float(move.to - maxi(move.from, 0)) * PROGRESS_WEIGHT
	if move.to > last_track and move.to < state.finish_progress():
		score += float(move.to - last_track) * 3.0
	return score


static func danger(state: MatchState, rules: LudoRulesConfig, seat: int, track_index: int) -> float:
	if rules.safe_squares_enabled and BoardLayout.is_safe_index(track_index):
		return 0.0
	var survival := 1.0
	var arms := state.arms()
	var last_track := BoardLayout.last_track_progress(arms)
	for other in state.seats:
		# Partners never capture each other in Team Up, so they are no threat.
		if other == seat or state.finish_order.has(other) or (state.same_team(seat, other) and not state.friendly_capture):
			continue
		for pawn in BoardLayout.PAWNS_PER_PLAYER:
			var progress := state.pawn_progress(other, pawn)
			if progress == MatchState.IN_BASE:
				if track_index == BoardLayout.start_index(other):
					survival *= 1.0 - float(rules.start_rolls.size()) / 6.0
				continue
			if progress > last_track:
				continue
			var other_index := BoardLayout.progress_to_track_index(other, progress, arms)
			var distance := posmod(track_index - other_index, BoardLayout.track_length(arms))
			if distance >= 1 and distance <= 6 and progress + distance <= last_track:
				survival *= 5.0 / 6.0
	return 1.0 - survival


static func _pawns_out(state: MatchState, seat: int) -> int:
	var count := 0
	for pawn in BoardLayout.PAWNS_PER_PLAYER:
		var progress := state.pawn_progress(seat, pawn)
		if progress != MatchState.IN_BASE and progress != state.finish_progress():
			count += 1
	return count
