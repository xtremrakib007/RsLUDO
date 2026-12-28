class_name MatchConfig
extends RefCounted
## Everything needed to start a match: mode, players and rules.
## Built by the setup screens and read by the game screen (and later the rules engine).

const SUPPORTED_PLAYER_COUNTS := [2, 3, 4]
## Classic Ludo also seats five and six, on a board with six arms.
const LUDO_PLAYER_COUNTS := [2, 3, 4, 5, 6]

var mode_id: String = ""
var players: Array[LudoPlayer] = []
## Ludo rules (Classic Ludo).
var rules: LudoRulesConfig
## Snakes & Ladders rules and the chosen board.
var snl_rules: SnlRules = SnlRules.new()
var board_id: String = ""
## Team Up: Classic Ludo played 2 vs 2 (offline, with bots, or online).
var team_mode: bool = false
## Seat (0..3) -> team id (0 or 1); default partners are opposite seats.
var team_by_seat: Dictionary = {0: 0, 1: 1, 2: 0, 3: 1}
## When false, a player cannot capture their teammate (the Team Up default).
var friendly_capture: bool = false
## Seat of the person who owns this device ("you"): their wins count in the
## profile stats. The first human seat offline; the player's own seat online.
var owner_seat: int = -1


## Seats used for a player count. Two players sit opposite each other;
## three use Red, Green and Yellow; five and six add Orange and Purple.
static func seats_for_count(count: int) -> Array[int]:
	var seats: Array[int] = []
	match count:
		2:
			seats = [0, 2]
		3:
			seats = [0, 1, 2]
		4:
			seats = [0, 1, 2, 3]
		5:
			seats = [0, 1, 2, 3, 4]
		6:
			seats = [0, 1, 2, 3, 4, 5]
	return seats


## How many players a game can have.
static func counts_for(p_mode_id: String) -> Array:
	return LUDO_PLAYER_COUNTS if p_mode_id == ClassicMode.ID else SUPPORTED_PLAYER_COUNTS


## Returns null when the mode is unknown or the player count is not supported.
static func create(p_mode_id: String, count: int, bots: int = 0) -> MatchConfig:
	var mode := ModeRegistry.get_mode(p_mode_id)
	if mode == null or not (count in counts_for(p_mode_id)):
		return null
	var config := MatchConfig.new()
	config.mode_id = p_mode_id
	config.rules = mode.default_rules()
	config.board_id = SnlBoards.all()[0].id
	var seats := seats_for_count(count)
	var bot_count := clampi(bots, 0, count - 1)
	for i in seats.size():
		var is_computer := i >= count - bot_count
		var control := LudoPlayer.ControlType.COMPUTER if is_computer else LudoPlayer.ControlType.LOCAL_HUMAN
		config.players.append(LudoPlayer.new(seats[i], default_name(seats[i], control), control))
	config.owner_seat = seats[0]
	return config


## The name of the game being played, for the board, the lobby and the result.
func game_title() -> String:
	if rules != null and rules.first_capture_wins:
		return "1 Kill Win"
	var mode := ModeRegistry.get_mode(mode_id)
	return mode.title if mode != null else ""


func set_team(seat: int, team_id: int) -> void:
	if seat in [0, 1, 2, 3]:
		team_by_seat[seat] = clampi(team_id, 0, 1)


func team_for_seat(seat: int) -> int:
	return int(team_by_seat.get(seat, seat % 2))


func player_count() -> int:
	return players.size()


func seats() -> Array[int]:
	var result: Array[int] = []
	for player in players:
		result.append(player.seat)
	return result


func player_at_seat(seat: int) -> LudoPlayer:
	for player in players:
		if player.seat == seat:
			return player
	return null



static func default_name(seat: int, control: int) -> String:
	if control == LudoPlayer.ControlType.COMPUTER:
		return "%s Bot" % Palette.seat_name(seat)
	return "%s Player" % Palette.seat_name(seat)


func set_player_control(index: int, control: int) -> bool:
	if index < 0 or index >= players.size():
		return false
	var player: LudoPlayer = players[index]
	if control == LudoPlayer.ControlType.COMPUTER and not player.is_bot() and human_count() <= 1:
		return false
	var had_default := player.display_name == default_name(player.seat, player.control_type)
	player.control_type = control
	if had_default:
		player.display_name = default_name(player.seat, control)
	# "You" must be a human seat: move to the first human when the owner becomes a bot.
	var owner := player_at_seat(owner_seat)
	if owner == null or owner.is_bot():
		for candidate in players:
			if not candidate.is_bot():
				owner_seat = candidate.seat
				break
	return true


func human_count() -> int:
	var count := 0
	for player in players:
		if not player.is_bot():
			count += 1
	return count


func bot_count() -> int:
	return players.size() - human_count()


## seat -> how that player's pawns look.
func looks() -> Dictionary:
	var result := {}
	for player in players:
		result[player.seat] = player.look
	return result


func is_bot(seat: int) -> bool:
	var player := player_at_seat(seat)
	return player != null and player.is_bot()
