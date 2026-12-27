class_name MatchSave
extends RefCounted
## Turns an unfinished offline match (Classic Ludo or Snakes & Ladders) into
## plain JSON-safe data and back, so it can be continued later on this device
## or, for signed-in players, on any device through the online server.

const VERSION := 1


## Saved data for a match in progress. saved_at is Unix time in seconds.
static func capture(config: MatchConfig, state: Variant) -> Dictionary:
	var players: Array = []
	for player in config.players:
		players.append({"seat": player.seat, "name": player.display_name, "control": player.control_type})
	var teams: Dictionary = {}
	for seat in config.team_by_seat:
		teams[str(seat)] = int(config.team_by_seat[seat])
	var data := {
		"version": VERSION,
		"saved_at": Time.get_unix_time_from_system(),
		"mode_id": config.mode_id,
		"config": {
			"players": players,
			"rules": config.rules.to_dict() if config.rules != null else {},
			"snl_rules": config.snl_rules.to_dict() if config.snl_rules != null else {},
			"board_id": config.board_id,
			"team_mode": config.team_mode,
			"team_by_seat": teams,
			"friendly_capture": config.friendly_capture,
			"owner_seat": config.owner_seat,
		},
	}
	if state is MatchState:
		data["state"] = _ludo_state_to_dict(state)
	elif state is SnlState:
		data["state"] = _snl_state_to_dict(state)
	return data


## True when the data describes a match that can be continued.
static func is_valid(data: Dictionary) -> bool:
	if data.is_empty() or data.get("cleared", false) or int(data.get("version", 0)) != VERSION:
		return false
	if ModeRegistry.get_mode(str(data.get("mode_id", ""))) == null:
		return false
	return data.get("config") is Dictionary and data.get("state") is Dictionary and restore_config(data) != null


## Rebuilds the match setup, or null when the data is unusable.
static func restore_config(data: Dictionary) -> MatchConfig:
	var saved: Dictionary = data.get("config", {}) if data.get("config") is Dictionary else {}
	var players: Array = saved.get("players", []) if saved.get("players") is Array else []
	var mode_id := str(data.get("mode_id", ""))
	var config := MatchConfig.create(mode_id, players.size())
	if config == null:
		return null
	var expected := MatchConfig.seats_for_count(players.size())
	config.players.clear()
	for entry in players:
		if not entry is Dictionary:
			return null
		var seat := int(entry.get("seat", -1))
		if not (seat in expected):
			return null
		var control := clampi(int(entry.get("control", 0)), LudoPlayer.ControlType.LOCAL_HUMAN, LudoPlayer.ControlType.COMPUTER)
		config.players.append(LudoPlayer.new(seat, str(entry.get("name", "Player")).substr(0, 24), control))
	if config.seats().size() != expected.size():
		return null
	if saved.get("rules") is Dictionary and not (saved.rules as Dictionary).is_empty():
		config.rules = LudoRulesConfig.from_dict(saved.rules)
		# Saves made before Dec 2026 stored the old default (end at the first finisher).
		# The game has no setting for it, so a continued match also plays on for every place.
		config.rules.play_until_one_left = true
	if saved.get("snl_rules") is Dictionary and not (saved.snl_rules as Dictionary).is_empty():
		config.snl_rules = SnlRules.from_dict(saved.snl_rules)
	var board_id := str(saved.get("board_id", config.board_id))
	for board in SnlBoards.all():
		if board.id == board_id:
			config.board_id = board_id
	config.team_mode = bool(saved.get("team_mode", false)) and players.size() == 4
	if saved.get("team_by_seat") is Dictionary:
		for key in saved.team_by_seat:
			config.set_team(int(key), int(saved.team_by_seat[key]))
	config.friendly_capture = bool(saved.get("friendly_capture", false))
	var owner := config.player_at_seat(int(saved.get("owner_seat", config.owner_seat)))
	if owner != null and not owner.is_bot():
		config.owner_seat = owner.seat
	return config


## The saved Classic Ludo position, or null when it does not fit the setup.
static func restore_ludo_state(data: Dictionary, config: MatchConfig) -> MatchState:
	var saved: Dictionary = data.get("state", {}) if data.get("state") is Dictionary else {}
	var state := MatchState.create(config.seats(), config.team_mode, config.team_by_seat, config.friendly_capture)
	var progress: Dictionary = saved.get("progress", {}) if saved.get("progress") is Dictionary else {}
	for seat in state.seats:
		var pawns: Variant = progress.get(str(seat))
		if not pawns is Array or (pawns as Array).size() != BoardLayout.PAWNS_PER_PLAYER:
			return null
		for i in BoardLayout.PAWNS_PER_PLAYER:
			var value := int(pawns[i])
			if value < MatchState.IN_BASE or value > BoardLayout.FINISH_PROGRESS:
				return null
			state.set_pawn_progress(seat, i, value)
	if not _restore_turn(state, saved, MatchState.Phase.GAME_OVER):
		return null
	return state


## The saved Snakes & Ladders position, or null when it does not fit the setup.
static func restore_snl_state(data: Dictionary, config: MatchConfig) -> SnlState:
	var saved: Dictionary = data.get("state", {}) if data.get("state") is Dictionary else {}
	var state := SnlState.create(config.seats())
	var positions: Dictionary = saved.get("positions", {}) if saved.get("positions") is Dictionary else {}
	for seat in state.seats:
		if not positions.has(str(seat)):
			return null
		var square := int(positions[str(seat)])
		if square < SnlState.OFF_BOARD or square > SnlBoard.LAST_SQUARE:
			return null
		state.set_position(seat, square)
	if not _restore_turn(state, saved, SnlState.Phase.GAME_OVER):
		return null
	return state


static func _restore_turn(state: Variant, saved: Dictionary, last_phase: int) -> bool:
	var turn := int(saved.get("turn_index", 0))
	var phase := int(saved.get("phase", 0))
	if turn < 0 or turn >= state.seats.size() or phase < 0 or phase > last_phase:
		return false
	state.turn_index = turn
	state.phase = phase
	state.last_roll = clampi(int(saved.get("last_roll", 0)), 0, 6)
	state.consecutive_sixes = maxi(0, int(saved.get("consecutive_sixes", 0)))
	var order: Array[int] = []
	if saved.get("finish_order") is Array:
		for seat in saved.finish_order:
			if int(seat) in state.seats and not (int(seat) in order):
				order.append(int(seat))
	state.finish_order = order
	return true


static func _ludo_state_to_dict(state: MatchState) -> Dictionary:
	var progress: Dictionary = {}
	for seat in state.seats:
		progress[str(seat)] = (state.progress[seat] as Array).duplicate()
	return {
		"progress": progress,
		"turn_index": state.turn_index,
		"phase": state.phase,
		"last_roll": state.last_roll,
		"consecutive_sixes": state.consecutive_sixes,
		"finish_order": Array(state.finish_order),
	}


static func _snl_state_to_dict(state: SnlState) -> Dictionary:
	var positions: Dictionary = {}
	for seat in state.seats:
		positions[str(seat)] = state.positions[seat]
	return {
		"positions": positions,
		"turn_index": state.turn_index,
		"phase": state.phase,
		"last_roll": state.last_roll,
		"consecutive_sixes": state.consecutive_sixes,
		"finish_order": Array(state.finish_order),
	}


## One line for the Continue button, e.g. "Classic Ludo - 4 players".
static func describe(data: Dictionary) -> String:
	var mode := ModeRegistry.get_mode(str(data.get("mode_id", "")))
	var config: Dictionary = data.get("config", {}) if data.get("config") is Dictionary else {}
	var count: int = (config.get("players", []) as Array).size() if config.get("players") is Array else 0
	var title := mode.title if mode != null else "Saved game"
	var rules: Variant = config.get("rules")
	if rules is Dictionary and bool(rules.get("first_capture_wins", false)):
		title = "1 Kill Win"
	if bool(config.get("team_mode", false)):
		return "%s - Team Up" % title
	return "%s - %d players" % [title, count]
