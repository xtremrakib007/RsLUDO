class_name MatchState
extends RefCounted
## Plain data describing a match in progress. Changed only by LudoRules.
## Pawn positions are seat-relative progress values (see BoardLayout):
## IN_BASE (-1), 0..50 track, 51..55 home column, 56 finished.

enum Phase { AWAITING_ROLL, AWAITING_MOVE, GAME_OVER }

const IN_BASE := -1

var seats: Array[int] = []
## seat -> Array of 4 progress values.
var progress: Dictionary = {}
var turn_index: int = 0
var phase: int = Phase.AWAITING_ROLL
var last_roll: int = 0
var consecutive_sixes: int = 0
## Seats in the order they brought all four pawns home.
var finish_order: Array[int] = []
var team_play: bool = false
var team_by_seat: Dictionary = {}
var friendly_kill: bool = true
var winning_team: int = -1


static func create(p_seats: Array[int], p_team_play: bool = false, p_team_by_seat: Dictionary = {}, p_friendly_kill: bool = true) -> MatchState:
	var state := MatchState.new()
	state.seats = p_seats.duplicate()
	state.team_play = p_team_play
	state.team_by_seat = p_team_by_seat.duplicate(true)
	state.friendly_kill = p_friendly_kill
	for seat in state.seats:
		var pawns: Array = []
		for i in BoardLayout.PAWNS_PER_PLAYER:
			pawns.append(IN_BASE)
		state.progress[seat] = pawns
	return state


func team_for_seat(seat: int) -> int:
	return int(team_by_seat.get(seat, -1))


func same_team(a: int, b: int) -> bool:
	return team_play and team_for_seat(a) >= 0 and team_for_seat(a) == team_for_seat(b)


func team_finished_pawns(team_id: int) -> int:
	var total := 0
	for seat in seats:
		if team_for_seat(seat) == team_id:
			total += pawns_finished(seat)
	return total


func team_has_won(team_id: int) -> bool:
	return team_play and team_finished_pawns(team_id) == BoardLayout.PAWNS_PER_PLAYER * 2


func current_seat() -> int:
	return seats[turn_index]


func pawn_progress(seat: int, pawn: int) -> int:
	return progress[seat][pawn]


func set_pawn_progress(seat: int, pawn: int, value: int) -> void:
	progress[seat][pawn] = value


func pawns_finished(seat: int) -> int:
	var count := 0
	for i in BoardLayout.PAWNS_PER_PLAYER:
		if pawn_progress(seat, i) == BoardLayout.FINISH_PROGRESS:
			count += 1
	return count


func has_finished(seat: int) -> bool:
	return pawns_finished(seat) == BoardLayout.PAWNS_PER_PLAYER


## Pawns standing on a main-track square, as Vector2i(seat, pawn).
func pawns_at_track_index(track_index: int) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for seat in seats:
		for i in BoardLayout.PAWNS_PER_PLAYER:
			var p := pawn_progress(seat, i)
			if BoardLayout.progress_to_track_index(seat, p) == track_index:
				result.append(Vector2i(seat, i))
	return result


## Higher is closer to winning. Used to rank players who did not finish.
func score(seat: int) -> int:
	var total := 0
	for i in BoardLayout.PAWNS_PER_PLAYER:
		total += pawn_progress(seat, i) + 1
	return total
