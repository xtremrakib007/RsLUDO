extends Node
## Session state shared between screens. No game rules live here.

## A saved game or the stats changed: "match" or "profile". OnlineService copies
## them to the signed-in account on the server.
signal progress_saved(slot: String)

const PROFILE_PATH := "user://profile.cfg"
const SAVED_MATCH_PATH := "user://saved_match.json"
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
## Unfinished offline match (MatchSave data), or {"cleared": true, "saved_at": ...}
## once it ended, so an older copy on the server does not bring it back.
var saved_match: Dictionary = {}
## Saved match the next game screen continues from; consumed by the board.
var resume_match: Dictionary = {}
## Unix time of the last change to the stats and history (for syncing with the server).
var profile_saved_at: float = 0.0


func _ready() -> void:
	_load_profile()
	_load_saved_match()


# --- Saved offline match --------------------------------------------------

func has_saved_match() -> bool:
	return MatchSave.is_valid(saved_match)


## Called by the board after every turn of an offline match.
func save_match(data: Dictionary) -> void:
	saved_match = data
	_write_saved_match()
	progress_saved.emit("match")


## Called when an offline match ends: it can no longer be continued.
func clear_saved_match() -> void:
	if saved_match.get("cleared", false) or saved_match.is_empty():
		return
	saved_match = {"cleared": true, "saved_at": Time.get_unix_time_from_system()}
	_write_saved_match()
	progress_saved.emit("match")


## Opens the saved match on its board. Returns false when there is nothing to continue.
func continue_saved_match() -> bool:
	if not has_saved_match():
		return false
	var config := MatchSave.restore_config(saved_match)
	var mode := ModeRegistry.get_mode(config.mode_id)
	match_config = config
	resume_match = saved_match.duplicate(true)
	SceneRouter.goto(mode.game_screen)
	return true


## Takes the saved match from the server when it is newer than this device's copy.
## Returns true when the local copy changed.
func merge_cloud_match(remote: Variant) -> bool:
	if not remote is Dictionary or (remote as Dictionary).is_empty():
		return false
	if float(remote.get("saved_at", 0.0)) <= float(saved_match.get("saved_at", 0.0)):
		return false
	saved_match = (remote as Dictionary).duplicate(true)
	_write_saved_match()
	return true


func _load_saved_match() -> void:
	if not FileAccess.file_exists(SAVED_MATCH_PATH):
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(SAVED_MATCH_PATH))
	saved_match = parsed if parsed is Dictionary else {}


func _write_saved_match() -> void:
	var file := FileAccess.open(SAVED_MATCH_PATH, FileAccess.WRITE)
	if file == null:
		push_warning("Could not save the match (error %d)." % FileAccess.get_open_error())
		return
	file.store_string(JSON.stringify(saved_match))


# --- Stats synced with the server -----------------------------------------

## Stats and history for the signed-in account on the server.
func profile_cloud_data() -> Dictionary:
	return {
		"saved_at": profile_saved_at,
		"avatar_seat": avatar_seat,
		"games_played": games_played,
		"games_won": games_won,
		"match_history": match_history.duplicate(true),
	}


## Takes the stats from the server when they are newer, or when this device has
## none yet (a new phone keeps the account's stats). Returns true when they changed.
func merge_cloud_profile(remote: Variant) -> bool:
	if not remote is Dictionary:
		return false
	var local_empty := games_played == 0 and match_history.is_empty()
	if float(remote.get("saved_at", 0.0)) <= profile_saved_at and not local_empty:
		return false
	avatar_seat = clampi(int(remote.get("avatar_seat", avatar_seat)), 0, BoardLayout.SEAT_COUNT - 1)
	games_played = maxi(0, int(remote.get("games_played", games_played)))
	games_won = clampi(int(remote.get("games_won", games_won)), 0, games_played)
	match_history.clear()
	if remote.get("match_history") is Array:
		for entry in remote.match_history:
			if entry is Dictionary and match_history.size() < HISTORY_LIMIT:
				match_history.append(entry)
	profile_saved_at = float(remote.get("saved_at", 0.0))
	_save_profile(false)
	return true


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
		profile_saved_at = float(cfg.get_value("stats", "saved_at", 0.0))
		var saved_history: Variant = cfg.get_value("stats", "match_history", [])
		if saved_history is Array:
			for entry in saved_history:
				if entry is Dictionary:
					match_history.append(entry)


## changed: the stats were changed on this device (not taken from the server).
func _save_profile(changed: bool = true) -> void:
	if changed:
		profile_saved_at = Time.get_unix_time_from_system()
	var cfg := ConfigFile.new()
	cfg.set_value("profile", "guest_name", guest_name)
	cfg.set_value("profile", "avatar_seat", avatar_seat)
	cfg.set_value("stats", "games_played", games_played)
	cfg.set_value("stats", "games_won", games_won)
	cfg.set_value("stats", "match_history", match_history)
	cfg.set_value("stats", "saved_at", profile_saved_at)
	var err := cfg.save(PROFILE_PATH)
	if err != OK:
		push_warning("Could not save profile (error %d)." % err)
	if changed:
		progress_saved.emit("profile")
