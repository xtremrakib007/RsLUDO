extends Node
## Session state shared between screens. No game rules live here.

const PROFILE_PATH := "user://profile.cfg"
const HISTORY_LIMIT := 30

## Local guest name; empty until the player chooses "Play as Guest".
var guest_name: String = ""
var avatar_seat: int = 0
var games_played: int = 0
var games_won: int = 0
var match_history: Array[Dictionary] = []
## Mode chosen on the home screen, used by the player-count screen.
var pending_mode_id: String = ClassicMode.ID
## Match being set up or played.
var match_config: MatchConfig = null
## Seats in finishing order for the last finished match (result screen).
var last_ranking: Array[int] = []
## Set by the board when the last match was played online (and in which tournament).
var last_match_online: bool = false
var last_match_tournament_id: String = ""


func _ready() -> void:
	_load_profile()


func has_profile() -> bool:
	return not guest_name.is_empty()


func create_guest_profile() -> void:
	guest_name = "Guest %04d" % (randi() % 10000)
	save_profile()


func save_profile() -> void:
	_save_profile()


func record_completed_match() -> void:
	if match_config == null or last_ranking.is_empty():
		return
	var mode := ModeRegistry.get_mode(match_config.mode_id)
	var winner := match_config.player_at_seat(last_ranking[0])
	if winner == null:
		return
	var won_by_guest := winner.display_name == guest_name
	var winner_name := winner.display_name
	if match_config.team_mode:
		var winning_team := match_config.team_for_seat(winner.seat)
		winner_name = "Team %s" % ("A" if winning_team == 0 else "B")
		for seat in match_config.seats():
			var teammate := match_config.player_at_seat(seat)
			if teammate != null and match_config.team_for_seat(seat) == winning_team and teammate.display_name == guest_name:
				won_by_guest = true
	games_played += 1
	if won_by_guest:
		games_won += 1
	match_history.push_front({
		"winner": winner_name,
		"mode": mode.title if mode != null else match_config.mode_id,
		"players": match_config.player_count(),
		"date": Time.get_datetime_string_from_system(),
		"won": winner.display_name == guest_name,
	})
	while match_history.size() > HISTORY_LIMIT:
		match_history.pop_back()
	_save_profile()


func clear_match_history() -> void:
	match_history.clear()
	games_played = 0
	games_won = 0
	_save_profile()


func _load_profile() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(PROFILE_PATH) == OK:
		guest_name = str(cfg.get_value("profile", "guest_name", ""))
		avatar_seat = clampi(int(cfg.get_value("profile", "avatar_seat", 0)), 0, BoardLayout.SEAT_COUNT - 1)
		games_played = maxi(0, int(cfg.get_value("stats", "games_played", 0)))
		games_won = maxi(0, int(cfg.get_value("stats", "games_won", 0)))
		var saved_history: Variant = cfg.get_value("stats", "match_history", [])
		if saved_history is Array:
			for entry in saved_history:
				if entry is Dictionary:
					match_history.append(entry)


func _save_profile() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("profile", "guest_name", guest_name)
	cfg.set_value("profile", "avatar_seat", avatar_seat)
	cfg.set_value("stats", "games_played", games_played)
	cfg.set_value("stats", "games_won", games_won)
	cfg.set_value("stats", "match_history", match_history)
	var err := cfg.save(PROFILE_PATH)
	if err != OK:
		push_warning("Could not save profile (error %d)." % err)
