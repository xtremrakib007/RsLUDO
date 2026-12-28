class_name LudoBot
extends RefCounted
## How the bots of matches on this phone choose a pawn. The online bots (server/src/bot.js)
## think the same way with the same numbers: change both together (tests/unit/
## test_bot_choices.gd and server/test/bot.test.js check them against the same positions).
##
## A bot tries every legal move and keeps the one that leaves the best position. It knows
## only what a person at the board sees, and the dice are rolled the same way for everyone.

## What a position is worth, in steps along the track. Found by playing thousands of
## matches: out (a pawn on the board instead of in base), safe (nobody can capture it),
## column (in the home column), home (a pawn home), pair (two together), risk (fear of
## losing a pawn before the next turn), hunt (chance to capture next turn), chased (an
## opponent a little further behind), rivals and leader (how much the opponents' positions
## count, and the best of them), again (rolling again).
const WEIGHTS := {"out": 28.0, "safe": 4.6, "column": 4.6, "home": 17.0, "pair": 1.0, "risk": 0.65, "hunt": 0.46, "chased": 0.23, "rivals": 1.0, "leader": 0.6, "again": 14.0}
## 1 Kill Win: the first capture wins, so being caught and catching count most.
const KILL_WEIGHTS := {"out": 24.0, "safe": 6.0, "column": 5.5, "home": 16.0, "pair": 2.0, "risk": 7.0, "hunt": 12.0, "chased": 1.0, "rivals": 0.5, "leader": 0.5, "again": 8.0}
const CAPTURE_WINS := 1000000.0
const ALL_HOME := 100000.0

var _state: MatchState
var _rules: LudoRulesConfig
var _w: Dictionary
var _arms: int
var _lap: int
var _last_track: int
var _home: int


func _init(state: MatchState, rules: LudoRulesConfig) -> void:
	_state = state
	_rules = rules
	_w = KILL_WEIGHTS if rules.first_capture_wins else WEIGHTS
	_arms = state.arms()
	_lap = BoardLayout.track_length(_arms)
	_last_track = BoardLayout.last_track_progress(_arms)
	_home = state.finish_progress()


## The move to play. With `rng`, moves that are as good as each other are played at random.
static func choose_move(state: MatchState, rules: LudoRulesConfig, moves: Array[LudoMove], rng: RandomNumberGenerator = null) -> LudoMove:
	if moves.is_empty():
		return null
	if moves.size() == 1:
		return moves[0]
	var bot := LudoBot.new(state, rules)
	var chosen: LudoMove = null
	var best := -INF
	for move in moves:
		var value := bot._score(state.progress, move, state.last_roll, true)
		if rng != null:
			value += rng.randf() * 0.05
		if value > best + 0.000001:
			best = value
			chosen = move
	return chosen


static func score_move(state: MatchState, rules: LudoRulesConfig, move: LudoMove) -> float:
	return LudoBot.new(state, rules)._score(state.progress, move, state.last_roll, true)


## The chance that a pawn of `seat` on `track_index` is captured before its next turn.
static func danger(state: MatchState, rules: LudoRulesConfig, seat: int, track_index: int) -> float:
	var bot := LudoBot.new(state, rules)
	if bot._is_safe(track_index):
		return 0.0
	var spared := 1.0
	for other in state.seats:
		if other != seat and not state.same_team(seat, other):
			spared *= 1.0 - bot._hit_chance(state.progress, other, track_index)
	return 1.0 - spared


func _is_safe(track_index: int) -> bool:
	return _rules.safe_squares_enabled and BoardLayout.is_safe_index(track_index)


## The value of one move. When it rolls again and `deep`, it is the average of the best
## that each next roll can do.
func _score(before: Dictionary, move: LudoMove, roll: int, deep: bool) -> float:
	var progress := before.duplicate(true)
	var own: Array = progress[move.seat]
	own[move.pawn] = move.to
	var at := BoardLayout.progress_to_track_index(move.seat, move.to, _arms)
	var captured := false
	if at >= 0 and not _is_safe(at):
		var attackers := own.count(move.to)
		for other in _state.seats:
			if other == move.seat or (_state.same_team(move.seat, other) and not _state.friendly_capture):
				continue
			var theirs: Array = progress[other]
			var group: Array[int] = []
			for i in theirs.size():
				if BoardLayout.progress_to_track_index(other, theirs[i], _arms) == at:
					group.append(i)
			if group.size() > 0 and group.size() <= attackers:
				captured = true
				for i in group:
					theirs[i] = MatchState.IN_BASE
	if captured and _rules.first_capture_wins:
		return CAPTURE_WINS
	if move.to == _home and own.count(_home) == own.size():
		return ALL_HOME
	var value := _evaluate(progress, move.seat)
	if roll != 6 and not captured and move.to != _home:
		return value
	if not deep:
		return value + float(_w.again)
	var sum := 0.0
	for next_roll in range(1, 7):
		# A third six in a row ends the turn.
		if next_roll == 6 and roll == 6 and _state.consecutive_sixes >= 2:
			sum += value
			continue
		var best := -INF
		for pawn in own.size():
			var to := LudoRules.target_progress(_rules, own[pawn], next_roll, _arms)
			if to >= 0:
				best = maxf(best, _score(progress, LudoMove.new(move.seat, pawn, own[pawn], to), next_roll, false))
		sum += value if best == -INF else best
	return sum / 6.0


## How good the position is for `seat`, whose turn has just ended.
func _evaluate(progress: Dictionary, seat: int) -> float:
	var mine: Array[int] = []
	var rivals: Array[int] = []
	for other in _state.seats:
		if other == seat or _state.same_team(seat, other):
			mine.append(other)
		else:
			rivals.append(other)
	var value := 0.0
	for own in mine:
		value += _standing(progress, own)
		for p in _exposed(progress, own):
			var at := BoardLayout.progress_to_track_index(own, p, _arms)
			var spared := 1.0
			var near := 0
			for other in rivals:
				spared *= 1.0 - _hit_chance(progress, other, at)
				near += _chasers(progress, other, at)
			var loss: float = _w.out + p
			value -= _w.risk * (1.0 - spared) * (loss + _w.again) + _w.chased * near * loss / 36.0
	var best := -INF
	var sum := 0.0
	for other in rivals:
		var worth := _standing(progress, other)
		sum += worth
		best = maxf(best, worth)
		for p in _exposed(progress, other):
			value += _w.hunt * _hit_chance(progress, seat, BoardLayout.progress_to_track_index(other, p, _arms)) * (_w.out + p)
	if not rivals.is_empty():
		value -= _w.rivals * sum / rivals.size() + _w.leader * best
	return value


## How far one player has got, in steps, with what each kind of place is worth.
func _standing(progress: Dictionary, seat: int) -> float:
	var value := 0.0
	var pawns: Array = progress[seat]
	for p: int in pawns:
		if p == MatchState.IN_BASE:
			continue
		value += _w.out + p
		if p == _home:
			value += _w.home
		elif p > _last_track:
			value += _w.column
		elif _is_safe(BoardLayout.progress_to_track_index(seat, p, _arms)):
			value += _w.safe
		elif pawns.count(p) > 1:
			value += _w.pair
	return value


## Where `seat` has single pawns that somebody could capture.
func _exposed(progress: Dictionary, seat: int) -> Array[int]:
	var out: Array[int] = []
	var pawns: Array = progress[seat]
	for p: int in pawns:
		if p >= 0 and p <= _last_track and pawns.count(p) == 1 and not _is_safe(BoardLayout.progress_to_track_index(seat, p, _arms)):
			out.append(p)
	return out


## The chance that `hunter` lands on `track_index` in one turn: with one roll, or with a six
## and then another roll (the six may move any pawn, or bring one out of base).
func _hit_chance(progress: Dictionary, hunter: int, track_index: int) -> float:
	# One bit for each roll that hits.
	var first := 0
	var second := 0
	for p: int in progress[hunter]:
		if p > _last_track:
			continue
		if p == MatchState.IN_BASE:
			var from_start := posmod(track_index - BoardLayout.start_index(hunter), _lap)
			if from_start >= 1 and from_start <= 6:
				second |= 1 << from_start
			continue
		var distance := posmod(track_index - BoardLayout.progress_to_track_index(hunter, p, _arms), _lap)
		if distance < 1 or distance > 12 or p + distance > _last_track:
			continue
		if distance <= 6:
			first |= 1 << distance
			second |= 1 << distance
		else:
			second |= 1 << (distance - 6)
	if first & (1 << 6):
		return _bits(first) / 6.0
	return (_bits(first) + _bits(second) / 6.0) / 6.0


static func _bits(value: int) -> float:
	var count := 0
	while value != 0:
		count += value & 1
		value >>= 1
	return float(count)


## Pawns of `hunter` 7 to 18 squares behind, which will be close soon.
func _chasers(progress: Dictionary, hunter: int, track_index: int) -> int:
	var count := 0
	for p: int in progress[hunter]:
		if p < 0 or p > _last_track:
			continue
		var distance := posmod(track_index - BoardLayout.progress_to_track_index(hunter, p, _arms), _lap)
		if distance >= 7 and distance <= 18 and p + distance <= _last_track:
			count += 1
	return count
