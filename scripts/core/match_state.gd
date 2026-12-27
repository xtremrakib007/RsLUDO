class_name MatchState
extends RefCounted
## Plain data describing a match in progress. Changed only by LudoRules.
## Pawn positions are seat-relative progress values (see BoardLayout):
## IN_BASE (-1), 0..50 track, 51..55 home column, 56 finished. With five or six
## players the track is longer: 0..76, 77..81 and 82.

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
## Team Up (2 vs 2) settings copied from MatchConfig, or from the server online.
var team_mode: bool = false
var team_by_seat: Dictionary = {}
var friendly_capture: bool = true
## Pawns each player races. Online Quick mode plays 2: pawns from this index on sit
## out (the server stores them as already home) and the board hides them.
var pawns_in_play: int = BoardLayout.PAWNS_PER_PLAYER


static func create(p_seats: Array[int], p_team_mode: bool = false, p_team_by_seat: Dictionary = {}, p_friendly_capture: bool = true) -> MatchState:
	var state := MatchState.new()
	state.seats = p_seats.duplicate()
	state.team_mode = p_team_mode
	state.team_by_seat = p_team_by_seat.duplicate(true)
	state.friendly_capture = p_friendly_capture
	for seat in state.seats:
		var pawns: Array = []
		for i in BoardLayout.PAWNS_PER_PLAYER:
			pawns.append(IN_BASE)
		state.progress[seat] = pawns
	return state


## Arms on this match's board: 4, or 6 with five or six players.
func arms() -> int:
	return BoardLayout.arms_for(seats.size())


func finish_progress() -> int:
	return BoardLayout.finish_progress(arms())


func track_index(seat: int, pawn: int) -> int:
	return BoardLayout.progress_to_track_index(seat, pawn_progress(seat, pawn), arms())


func current_seat() -> int:
	return seats[turn_index]


## Team id of a seat in Team Up; every seat is its own side otherwise.
func team_of(seat: int) -> int:
	if team_mode:
		return int(team_by_seat.get(seat, seat % 2))
	return -1 - seat


## True for two different seats on the same Team Up team.
func same_team(a: int, b: int) -> bool:
	return team_mode and a != b and team_of(a) == team_of(b)


## The teammate of `seat` in Team Up, or -1.
func partner_of(seat: int) -> int:
	if not team_mode:
		return -1
	for other in seats:
		if same_team(seat, other):
			return other
	return -1


## Whose pawns `seat` moves on its turn: its own, or in Team Up its partner's once
## all its own pawns are home (a finished partner keeps rolling to help).
func moving_seat(seat: int) -> int:
	if team_mode and finish_order.has(seat):
		var partner := partner_of(seat)
		if partner >= 0 and not finish_order.has(partner):
			return partner
	return seat


## False once a seat has nothing left to do (finished, and no partner to help).
func takes_turns(seat: int) -> bool:
	return not finish_order.has(seat) or moving_seat(seat) != seat


func pawn_progress(seat: int, pawn: int) -> int:
	return progress[seat][pawn]


func set_pawn_progress(seat: int, pawn: int, value: int) -> void:
	progress[seat][pawn] = value


func pawns_finished(seat: int) -> int:
	var count := 0
	for i in pawns_in_play:
		if pawn_progress(seat, i) == finish_progress():
			count += 1
	return count


func has_finished(seat: int) -> bool:
	return pawns_finished(seat) == pawns_in_play


## Pawns standing on a main-track square, as Vector2i(seat, pawn).
func pawns_at_track_index(index: int) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for seat in seats:
		for i in BoardLayout.PAWNS_PER_PLAYER:
			if track_index(seat, i) == index:
				result.append(Vector2i(seat, i))
	return result


## Higher is closer to winning. Used to rank players who did not finish.
func score(seat: int) -> int:
	var total := 0
	for i in BoardLayout.PAWNS_PER_PLAYER:
		total += pawn_progress(seat, i) + 1
	return total
