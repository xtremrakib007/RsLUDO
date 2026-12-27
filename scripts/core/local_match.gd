class_name LocalMatch
extends RefCounted
## An offline match: owns the state, dice and rules for one game on this device.
## Online matches (Phase 6) will get the same events from the server instead.

var config: MatchConfig
var rules: LudoRulesConfig
var dice: Dice
var state: MatchState


func _init(p_config: MatchConfig, p_dice: Dice = null) -> void:
	config = p_config
	rules = config.rules
	dice = p_dice if p_dice != null else Dice.new()
	restart()


## Puts every pawn back in its base and gives the first turn to the first seat.
func restart() -> void:
	state = MatchState.create(config.seats(), config.team_mode, config.team_by_seat, config.friendly_capture)
	if rules != null and rules.first_capture_wins:
		# 1 Kill Win: one pawn each is already out, so the hunt starts at once.
		for seat in state.seats:
			state.set_pawn_progress(seat, 0, 0)


func roll() -> Array[GameEvent]:
	return LudoRules.apply_roll(state, rules, dice.roll())


func legal_moves() -> Array[LudoMove]:
	if state.phase != MatchState.Phase.AWAITING_MOVE:
		return [] as Array[LudoMove]
	return LudoRules.legal_moves(state, rules, state.last_roll)


func move(chosen: LudoMove) -> Array[GameEvent]:
	return LudoRules.apply_move(state, rules, chosen)


func ranking() -> Array[int]:
	return LudoRules.ranking(state)
